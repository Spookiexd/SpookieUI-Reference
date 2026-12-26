-- Dungeon map window, the frame (docs/mockups/dungeon-map-v1, approved 2026-12-17: src.html is the look and the rules,
-- spec.md the grid, art and motion; the live mock-up wins where they differ). 1246 x 702 units (wider since 0.99.538, the
-- user: "like the map in game"): the header with the dungeon's name and its menu, the gold line of bosses killed, the map
-- (1002 x 668) and the side column (floors, then the
-- bosses in kill order). Model.lua decides what goes where; this file draws it and moves it.
--
-- The map: the client's own room pictures (Data/DungeonRooms.lua), every floor in one world so a floor change never moves
-- the view. One scaled canvas (Frame:SetScale = units a yard) holds the pictures; the pins, marks and names stand on an
-- unscaled layer above it and keep their size at any zoom, riding on their world anchors while the view glides. The floor
-- you look at is muted (desaturation .58, vertex .74; lava rooms .5 / .5), the other floors grey behind (desaturated,
-- vertex .5, alpha .42). The lit room: a warm edge (16 flat textures masked by the room's own picture, 1.6 and 3.2 units
-- out in 8 directions) under a brighter copy of it, a copy added on top (ADD .16) and a warm wash (ADD .12); the edge
-- breathes .72 <-> 1 in 2.4 s (an AnimationGroup, off in combat and with Reduce motion). "Last known": the edge only, flat,
-- no copies, no breathing.
--
-- Bosses: the dungeon run window's own portrait (Modules/DungeonWindow/Window.lua Wn.Kit.Portrait and Wn.Picture: the
-- game's portrait camera from the display id, a framed model where that camera fails, the elite mark without a model; the
-- 1 / 2 / 1 ring, silver with the vignettekill star for a rare, killed = grey with the check). Kills only from the game:
-- DungeonRuns' run (ENCOUNTER_END) and the run window's (the loot window's npc id, for rares).
--
-- Taint and combat (rulebook): no secure frame of ours in the window (it opens, closes and is dragged in combat); nothing
-- moves by itself in combat (a new room lights at once, no glide, no breathing); the player's own zoom, drag and clicks
-- still glide. The header's world map button lays the shared secure click layer (UI/Widgets.lua ClickLayer) over itself
-- out of combat: the player's click clicks the minimap's zone text button, which runs Blizzard's own ToggleWorldMap - never
-- our code opening Blizzard's map. Tooltips are GameTooltip, right of what you point at (left only when the screen has no
-- room), top level with it, a small soft shadow of ours behind it, no mouse.
local _, ns = ...

local Wm = {}
ns.DungeonMapWindow = Wm

local M = ns.DungeonMapModel
local Guard = ns.Guard("dungeon map")
local Plain = ns.Plain or function(v) return v end

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\DungeonMap\\"
local FONT = "Fonts\\FRIZQT__.TTF"
local VW, VH, W, H, HEAD, SIDE = M.VW, M.VH, M.W, M.H, M.HEAD, M.SIDE
local HALF = math.pi / 2

local function Rgb(h) return { tonumber(h:sub(2, 3), 16) / 255, tonumber(h:sub(4, 5), 16) / 255, tonumber(h:sub(6, 7), 16) / 255 } end
local C = {
	bg = Rgb("#100e0c"), vp = Rgb("#0b0a09"), side = Rgb("#14110e"), line = Rgb("#3b3122"), soft = Rgb("#e6cc80"), gold = Rgb("#ffd100"),
	warm = Rgb("#ffc45e"), mute = Rgb("#a39a88"), edge = Rgb("#6b5630"), corner = Rgb("#f0cd78"), prBg = Rgb("#2c251a"), prA = Rgb("#a3741d"),
	prB = Rgb("#ffd761"), btn = Rgb("#fff1c4"), btnEdge = Rgb("#c9a24f"), zbEdge = Rgb("#57482d"), selEdge = Rgb("#e6c46a"), row = Rgb("#be9c62"),
	numBg = Rgb("#0b0907"), ok = Rgb("#4fd35a"), card = Rgb("#15110d"), cardMute = Rgb("#b5ab98"), rare = { 0.89, 0.91, 0.94 },
	dead = { 0.65, 0.61, 0.53 }, room = { 1, 0.91, 0.70 }, last = { 0.79, 0.74, 0.62 }, sub = { 0.85, 0.81, 0.74 }, deadRow = Rgb("#9a917e"),
	rareRow = Rgb("#e4e8ef"), nbBg = Rgb("#1d1810"), nbEdge = Rgb("#c9a45a"), white = { 1, 1, 1 }, roomRing = { 0.73, 0.65, 0.48 },
	menu = Rgb("#120f0c"), off = Rgb("#8d8672"),
	quality = { [0] = Rgb("#9d9d9d"), [1] = Rgb("#ffffff"), [2] = Rgb("#1eff00"), [3] = Rgb("#0070dd"), [4] = Rgb("#a335ee"), [5] = Rgb("#ff8000") },
}
Wm.C = C

local function Kit() return ns.DungeonWindow and ns.DungeonWindow.Kit end

--------------------------------------------------------------------------------
-- Motion: the mock-up's table (Model.T), ease-out (.23, 1, .32, 1), ease-in for leaving. Reduce motion = the end state at
-- once; in combat only what the player just did moves (clicked = true).
--------------------------------------------------------------------------------

local function OUT(t) local W2 = ns.DungeonWindow return W2 and W2.OUT and W2.OUT(t) or 1 - (1 - t) ^ 3 end
local function IN(t) local W2 = ns.DungeonWindow return W2 and W2.IN and W2.IN(t) or t * t * t end
local function Reduced() return ns.Motion == nil or ns.Motion.reduced == true end
local combat = false
local function InFight() return combat or (InCombatLockdown and InCombatLockdown()) or false end

local function Run(owner, slot, seconds, step, done, ease, clicked)
	local Motion = ns.Motion
	if Reduced() or not seconds or seconds <= 0 or (InFight() and not clicked) then
		if Motion then Motion.Stop(owner, slot) end
		step(1)
		if done then done() end
		return
	end
	Motion.Run(owner, slot, seconds, 0, step, done, ease or OUT)
end
local function Stop(owner, slot) if ns.Motion then ns.Motion.Stop(owner, slot) end end

--------------------------------------------------------------------------------
-- Small parts
--------------------------------------------------------------------------------

local function Tex(parent, layer, sub, color, alpha)
	local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
	if color then t:SetColorTexture(color[1], color[2], color[3], alpha or 1) end
	return t
end

local function Font(parent, size, color, layer, flags)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY")
	fs:SetFont(FONT, size, flags or "")
	if color then fs:SetTextColor(color[1], color[2], color[3]) end
	fs:SetWordWrap(false)
	return fs
end

-- Atlas by its base name (never "-c60": L.AtlasName's rule), else the file.
local function HasAtlas(name)
	return name and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end
local function Atlas(t, name, file)
	if HasAtlas(name) then t:SetAtlas(name) return true end
	if HasAtlas(name .. "-c60") then t:SetAtlas(name .. "-c60") return true end
	if file then t:SetTexture(file) return true end
	return false
end

local meters = {}
local function Measure(text, size)
	local m = meters[size]
	if not m then
		m = UIParent:CreateFontString(nil, "BACKGROUND")
		m:SetFont(FONT, size, "OUTLINE")
		m:Hide()
		meters[size] = m
	end
	m:SetText(text)
	local w = Plain(m.GetUnboundedStringWidth and m:GetUnboundedStringWidth() or m:GetStringWidth(), "number")
	if not w or w <= 0 then w = #text * size * 0.55 end
	return w
end
Wm.Measure = Measure

-- One picture piece on the canvas: its centre, size and turn. A right-angle turn uses the eight-value SetTexCoord on a
-- frame of swapped width and height (Blizzard's EquipmentFlyout form, no rotation); any other turn SetRotation (the
-- study's recipe; scripts/17-recipe.js). dx, dy: an offset in canvas units (the lit edge). Works for MaskTextures too.
local TURNS = {
	[0] = { 0, 0, 0, 1, 1, 0, 1, 1 },  -- UL, LL, UR, LR
	[1] = { 1, 0, 0, 0, 1, 1, 0, 1 },  -- 90 degrees counter-clockwise
	[2] = { 1, 1, 1, 0, 0, 1, 0, 0 },
	[3] = { 0, 1, 1, 1, 0, 0, 1, 0 },  -- 90 degrees clockwise (the unturned models' -90)
}
local function PlacePiece(t, p, canvas, dx, dy, grow)
	t:ClearAllPoints()
	t:SetPoint("CENTER", canvas, "TOPLEFT", p.x + (dx or 0), -(p.y + (dy or 0)))
	local q = p.rot / HALF
	local k = math.floor(q + 0.5)
	local w, h = p.w * (grow or 1), p.h * (grow or 1)
	if math.abs(q - k) < 0.001 then
		k = k % 4
		local c = TURNS[k]
		if k % 2 == 1 then t:SetSize(h, w) else t:SetSize(w, h) end
		if t.SetRotation then t:SetRotation(0) end
		t:SetTexCoord(c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8])
	else
		t:SetSize(w, h)
		t:SetTexCoord(0, 1, 0, 1)
		t:SetRotation(p.rot)
	end
end
Wm.PlacePiece = PlacePiece

-- The soft shadow behind GameTooltip while one of ours shows (a frame of ours on the tooltip; nothing written on it).
local tipShadow
local function TipShadow(on)
	if not tipShadow then
		local K = Kit()
		tipShadow = CreateFrame("Frame", nil, UIParent)
		tipShadow:SetFrameStrata("TOOLTIP")
		tipShadow:EnableMouse(false)
		if K and K.Shadow then tipShadow.s = K.Shadow(tipShadow, 0.55) end
		tipShadow:Hide()
	end
	if on and GameTooltip:IsShown() then
		tipShadow:ClearAllPoints()
		tipShadow:SetPoint("TOPLEFT", GameTooltip, "TOPLEFT", 3, -3)
		tipShadow:SetPoint("BOTTOMRIGHT", GameTooltip, "BOTTOMRIGHT", -3, 3)
		tipShadow:SetFrameLevel(math.max(1, GameTooltip:GetFrameLevel() - 1))
		tipShadow:Show()
	else
		tipShadow:Hide()
	end
end

-- GameTooltip right of what you point at, top level with it; left only when the screen has no room.
local function Tip(owner, fill)
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	fill(GameTooltip)
	GameTooltip:Show()
	GameTooltip:ClearAllPoints()
	local k = owner:GetEffectiveScale() / UIParent:GetEffectiveScale()
	local right = Plain(owner:GetRight(), "number") or 0
	local tw = (Plain(GameTooltip:GetWidth(), "number") or 200) * GameTooltip:GetEffectiveScale() / UIParent:GetEffectiveScale()
	if right * k + 6 + tw > (UIParent:GetWidth() or 1920) - 4 then
		GameTooltip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -6, 0)
	else
		GameTooltip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 6, 0)
	end
	TipShadow(true)
end
local function HideTip()
	GameTooltip:Hide()
	TipShadow(false)
end
Wm.Tip = Tip

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------

local win
local P = {}           -- parts
local S = { view = { z = 1, cx = 0, cy = 0 } }
local db               -- the module's settings (views per dungeon, the window's place)
local E = {}           -- what stands on the overlay: { kind, key, frame, wx, wy, ox, oy }
local placed           -- Model.Layout's last answer
local Remember         -- (below: each dungeon's floor and view kept)
local picks = {}       -- its stable picks per dungeon and floor

function Wm.SetDB(settings) db = settings end
local function Settings() return db or {} end

--------------------------------------------------------------------------------
-- Kills, quests
--------------------------------------------------------------------------------

local function KilledAt(b)
	if S.preview then return S.preview.dead and S.preview.dead[b.name] or nil end
	local Runs = ns.DungeonRuns
	local run = Runs and Runs.RunFor and Runs.RunFor(S.key)
	local t = run and b.id and run.killed and run.killed[b.id]
	if type(t) == "number" then return t end
	local R, Mo = ns.DungeonWindowRun, ns.DungeonWindowModel
	local cur = R and R.Current and R.Current()
	if cur and cur.key == S.key and Mo and b.id and type(cur.killed) == "table" then
		local i = Mo.IndexOfNpc(Mo.Bosses(S.key), b.id)
		t = i and cur.killed[i]
		if type(t) == "number" then return t end
	end
	return nil
end
local function Dead(b) return KilledAt(b) ~= nil end
Wm.KilledAt = KilledAt

-- The player's quests in this dungeon: their targets on bosses (a badge on the pin, a line on the card) and elsewhere
-- inside (a mark with what to get and its count). Only quests in the log (DungeonGuide.State "active").
local function Quests(d, bosses)
	if S.preview then return S.preview.quests or { boss = {}, spots = {} } end
	local out = { boss = {}, spots = {} }
	local G = ns.DungeonGuide
	if not (G and G.All and G.State and ns.Data and ns.Data.Quests) then return out end
	local dungeon
	for _, g in ipairs(G.All()) do if g.key == S.key then dungeon = g break end end
	if not dungeon then return out end
	local bossOf = {}
	for _, b in ipairs(bosses) do
		if b.id then bossOf[b.id] = b end
		for _, m in ipairs(b.members or {}) do bossOf[m] = b end
	end
	for _, questKey in ipairs(dungeon.quests or {}) do
		local quest = ns.Data.Quests[questKey]
		local ok, state = pcall(G.State, questKey)
		if quest and ok and state == "active" then
			local title = G.Title and G.Title(questKey) or quest.title
			local questID = G.QuestID and G.QuestID(questKey)
			local objectives = questID and C_QuestLog and C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questID)
			for _, target in ipairs(quest.targets or {}) do
				if type(target) == "table" and target.inside and (not d.map or target.c == d.map) then
					local what = target.item or target.name or "?"
					local kind = target.item and "loot" or (target.kind == "object" and "use" or "kill")
					local have, need = 0, 1
					for _, o in ipairs(type(objectives) == "table" and objectives or {}) do
						local text = Plain(o.text, "string")
						if text and (text:find(what, 1, true) or (target.name and text:find(target.name, 1, true))) then
							have, need = Plain(o.numFulfilled, "number") or 0, Plain(o.numRequired, "number") or 1
							break
						end
					end
					local q = { q = title, what = what, have = have, need = need, kind = kind }
					local boss = target.kind == "npc" and target.id and bossOf[target.id]
					if boss and boss.id then
						out.boss[boss.id] = q
					elseif type(target.x) == "number" and type(target.y) == "number" then
						q.x, q.y = -target.y, -target.x
						q.floor = M.FloorOfPoint(d, q.x, q.y, target.z)
						if q.floor then out.spots[#out.spots + 1] = q end
					end
				end
			end
		end
	end
	return out
end

local QUEST_ICON = { kill = "crosshair_attack_48", loot = "crosshair_lootall_48", use = "crosshair_interact_48" }

--------------------------------------------------------------------------------
-- Building the window
--------------------------------------------------------------------------------

local function Corners(f)
	-- the dungeon window's gold corner brackets: 11 x 2 and 2 x 11 at each corner of the 3-unit frame
	for _, c in ipairs({ { "TOPLEFT", -3, 3 }, { "TOPRIGHT", 3, 3 }, { "BOTTOMLEFT", -3, -3 }, { "BOTTOMRIGHT", 3, -3 } }) do
		local a = Tex(f, "OVERLAY", 7, C.corner) a:SetSize(11, 2) a:SetPoint(c[1], c[2], c[3])
		local b = Tex(f, "OVERLAY", 7, C.corner) b:SetSize(2, 11) b:SetPoint(c[1], c[2], c[3])
	end
end

local function HeadButton(parent, icon)
	local K = Kit()
	local b
	if K and K.IconButton then
		b = K.IconButton(parent, "Close")
		b:SetSize(20, 20)
		b.icon:SetTexture(icon) b.shade:SetTexture(icon)
		b.icon:SetSize(13, 13) b.shade:SetSize(13, 13)
	else
		b = CreateFrame("Button", nil, parent)
		b:SetSize(20, 20)
		b.icon = b:CreateTexture(nil, "ARTWORK") b.icon:SetSize(13, 13) b.icon:SetPoint("CENTER") b.icon:SetTexture(icon)
	end
	return b
end

local pools = {}
local function Pool(name, make)
	local p = pools[name]
	if not p then p = { list = {}, used = 0, make = make } pools[name] = p end
	return p
end
local function Take(pool)
	pool.used = pool.used + 1
	local o = pool.list[pool.used]
	if not o then o = pool.make() pool.list[pool.used] = o end
	return o
end
local function Begin(pool) pool.used = 0 end
local function Finish(pool) for i = pool.used + 1, #pool.list do pool.list[i]:Hide() end end

local function Build()
	if win then return end
	local K = Kit()
	win = CreateFrame("Frame", "SpookieUIDungeonMapWindow", UIParent)
	win:SetSize(W, H)
	win:SetFrameStrata("HIGH")
	win:SetToplevel(true)
	win:SetClampedToScreen(true)
	win:EnableMouse(true)
	win:SetMovable(true)
	win:Hide()
	if K and K.Shadow then P.shadow = K.Shadow(win, 1) end
	if K and K.Plate then P.plate = K.Plate(win, C.bg) else Tex(win, "BACKGROUND", -4, C.bg):SetAllPoints() end
	Corners(win)
	if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "SpookieUIDungeonMapWindow") end -- Esc closes it

	-- header: the dungeon's picture under a dark gradient, its name, the dungeon menu, world map and close
	local head = CreateFrame("Frame", nil, win)
	head:SetPoint("TOPLEFT") head:SetPoint("TOPRIGHT") head:SetHeight(HEAD)
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnDragStart", function() win:StartMoving() end)
	head:SetScript("OnDragStop", Guard(function()
		win:StopMovingOrSizing()
		local x, y = win:GetLeft(), win:GetTop()
		if Plain(x, "number") and Plain(y, "number") and not S.preview then Settings().dmPoint = { x = math.floor(x + 0.5), y = math.floor(y + 0.5) } end
	end))
	P.head = head
	P.ban = Tex(head, "BACKGROUND", 0)
	P.ban:SetAllPoints()
	P.banShade = {}
	-- linear-gradient(90deg, rgba(16,14,12,.94), rgba(16,14,12,.5) 45%, rgba(16,14,12,.82))
	local g1 = Tex(head, "BACKGROUND", 1) g1:SetPoint("TOPLEFT") g1:SetPoint("BOTTOMLEFT") g1:SetWidth(W * 0.45)
	local g2 = Tex(head, "BACKGROUND", 1) g2:SetPoint("TOPRIGHT") g2:SetPoint("BOTTOMRIGHT") g2:SetPoint("LEFT", g1, "RIGHT")
	for _, g in ipairs({ { g1, 0.94, 0.5 }, { g2, 0.5, 0.82 } }) do
		g[1]:SetColorTexture(1, 1, 1, 1)
		if CreateColor and g[1].SetGradient then
			g[1]:SetGradient("HORIZONTAL", CreateColor(C.bg[1], C.bg[2], C.bg[3], g[2]), CreateColor(C.bg[1], C.bg[2], C.bg[3], g[3]))
		else
			g[1]:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], (g[2] + g[3]) / 2)
		end
	end
	P.name = Font(head, 16, C.gold, "OVERLAY")
	P.name:SetShadowColor(0, 0, 0, 1) P.name:SetShadowOffset(0, -1)
	P.name:SetPoint("LEFT", 12, 0)
	P.dd = CreateFrame("Button", "SpookieUIDungeonMapMenuButton", head)
	P.dd:SetSize(20, 20)
	P.dd:SetPoint("LEFT", P.name, "RIGHT", 6, 0)
	P.dd.t = P.dd:CreateTexture(nil, "ARTWORK") P.dd.t:SetAllPoints()
	Atlas(P.dd.t, "common-dropdown-a-button", "Interface\\Buttons\\UI-ScrollBar-ScrollDownButton-Up")
	P.dd:SetScript("OnEnter", function(self) Atlas(self.t, "common-dropdown-a-button-hover", nil) Tip(self, function(t) t:AddLine("Another dungeon", 1, 1, 1) end) end)
	P.dd:SetScript("OnLeave", function(self) if not (P.menu and P.menu:IsShown()) then Atlas(self.t, "common-dropdown-a-button", nil) end HideTip() end)
	P.dd:SetScript("OnClick", Guard(function() Wm.Menu(not (P.menu and P.menu:IsShown())) end))
	P.close = HeadButton(head, (K and K.MEDIA or "Interface\\AddOns\\SpookieUI\\Media\\DungeonWindow\\") .. "Close.png")
	P.close:SetPoint("RIGHT", -8, 0)
	P.close:SetScript("OnClick", Guard(function() Wm.Close() end))
	P.world = HeadButton(head, MEDIA .. "WorldMap.png")
	P.world:SetPoint("RIGHT", P.close, "LEFT", -3, 0)
	P.world:HookScript("OnEnter", function(self)
		Tip(self, function(t)
			t:AddLine("World map", 1, 1, 1)
			if InFight() then t:AddLine("After the fight", C.mute[1], C.mute[2], C.mute[3]) end
		end)
	end)
	P.world:HookScript("OnLeave", function() HideTip() end)
	if ns.Widgets and ns.Widgets.ClickLayer then
		-- the player's click on the minimap's zone text button (Blizzard's ToggleWorldMap), then ours closes
		ns.Widgets.ClickLayer(P.world, {
			target = function() return MinimapCluster and MinimapCluster.ZoneTextButton end,
			ready = function() return not (WorldMapFrame and WorldMapFrame:IsShown()) end,
			after = function()
				Wm.Close(true)
				-- (the world map the player just opened glides to this dungeon's way in: SpookieUI Map's glide, out of combat)
				local Ov = ns.DungeonMapOverlay
				if Ov and Ov.ToEntrance and not InFight() then pcall(Ov.ToEntrance) end
			end,
		})
	end
	-- (no layer: in a fight, or no zone text button on this client) the click only says how
	P.world:SetScript("OnClick", Guard(function()
		if InFight() then return end
		ns.Print("The world map: click the zone name above the minimap.")
	end))

	-- the gold line: bosses killed of all
	P.pr = Tex(win, "ARTWORK", 0, C.prBg) P.pr:SetPoint("TOPLEFT", 0, -HEAD) P.pr:SetPoint("TOPRIGHT", 0, -HEAD) P.pr:SetHeight(2)
	P.prFill = Tex(win, "ARTWORK", 1) P.prFill:SetPoint("TOPLEFT", 0, -HEAD) P.prFill:SetHeight(2) P.prFill:SetWidth(1)
	P.prFill:SetColorTexture(1, 1, 1, 1)
	if CreateColor and P.prFill.SetGradient then
		P.prFill:SetGradient("HORIZONTAL", CreateColor(C.prA[1], C.prA[2], C.prA[3], 1), CreateColor(C.prB[1], C.prB[2], C.prB[3], 1))
	end
	P.prO = { v = 0, apply = function(o) P.prFill:SetWidth(math.max(0.01, W * o.v)) P.prFill:SetShown(o.v > 0) end }

	-- the map
	local vp = CreateFrame("Frame", "SpookieUIDungeonMapView", win)
	vp:SetPoint("TOPLEFT", 0, -(HEAD + 2))
	vp:SetSize(VW, VH)
	vp:SetClipsChildren(true)
	vp:EnableMouse(true)
	vp:EnableMouseWheel(true)
	Tex(vp, "BACKGROUND", -8, C.vp):SetAllPoints()
	P.vp = vp
	P.canvas = CreateFrame("Frame", nil, vp)
	P.canvas:SetSize(1, 1)
	P.canvas:SetPoint("TOPLEFT")
	-- layers on the canvas, low to high: the art under every floor, the other floors, the floor you look at, the light
	-- (sibling frames of one level draw in no fixed order: each layer its own level)
	local base = P.canvas:GetFrameLevel()
	P.under = CreateFrame("Frame", nil, P.canvas) P.under:SetAllPoints() P.under:SetFrameLevel(base + 1)
	P.other = CreateFrame("Frame", nil, P.canvas) P.other:SetAllPoints() P.other:SetAlpha(0.42) P.other:SetFrameLevel(base + 2)
	P.cur = CreateFrame("Frame", nil, P.canvas) P.cur:SetAllPoints() P.cur:SetFrameLevel(base + 3)
	P.lit = {}
	for i = 1, 2 do
		local g = CreateFrame("Frame", nil, P.canvas) g:SetAllPoints() g:SetFrameLevel(base + 4 + (i - 1) * 3)
		g.edges = CreateFrame("Frame", nil, g) g.edges:SetAllPoints() g.edges:SetFrameLevel(g:GetFrameLevel() + 1)
		g.copies = CreateFrame("Frame", nil, g) g.copies:SetAllPoints() g.copies:SetFrameLevel(g:GetFrameLevel() + 2)
		g:Hide()
		g.ag = g.edges:CreateAnimationGroup()
		g.ag:SetLooping("BOUNCE")
		local a = g.ag:CreateAnimation("Alpha")
		a:SetFromAlpha(1) a:SetToAlpha(0.72) a:SetDuration(M.T.breathe / 2) a:SetSmoothing("IN_OUT")
		g.pools = {}
		P.lit[i] = g
	end
	P.litCur = 1
	-- the vignette (src.html .vp::after: clear to 62 %, rgba(0,0,0,.5) at the edge): four soft edges over the pictures
	P.vignette = CreateFrame("Frame", nil, vp)
	P.vignette:SetAllPoints()
	P.vignette:SetFrameLevel(P.canvas:GetFrameLevel() + 15)
	for _, side in ipairs({ { "LEFT", "HORIZONTAL", 140, true }, { "RIGHT", "HORIZONTAL", 140, false }, { "TOP", "VERTICAL", 126, false }, { "BOTTOM", "VERTICAL", 126, true } }) do
		local t = P.vignette:CreateTexture(nil, "OVERLAY")
		t:SetColorTexture(1, 1, 1, 1)
		if side[1] == "LEFT" or side[1] == "RIGHT" then t:SetPoint("TOP" .. side[1]) t:SetPoint("BOTTOM" .. side[1]) t:SetWidth(side[3])
		else t:SetPoint(side[1] .. "LEFT") t:SetPoint(side[1] .. "RIGHT") t:SetHeight(side[3]) end
		local dark, clear = CreateColor and CreateColor(0, 0, 0, 0.5), CreateColor and CreateColor(0, 0, 0, 0)
		if dark and t.SetGradient then
			if side[4] then t:SetGradient(side[2], dark, clear) else t:SetGradient(side[2], clear, dark) end
		else t:SetColorTexture(0, 0, 0, 0.2) end
	end
	-- the overlay: pins, marks and names keep their size at any zoom
	P.ov = CreateFrame("Frame", nil, vp)
	P.ov:SetAllPoints()
	P.ov:SetFrameLevel(P.canvas:GetFrameLevel() + 20)
	-- the zoom buttons, bottom right, 8 in, 3 apart
	P.zoom = {}
	for i, which in ipairs({ "in", "out" }) do
		local b = CreateFrame("Button", nil, vp)
		b:SetSize(22, 22)
		b:SetFrameLevel(P.ov:GetFrameLevel() + 30)
		if i == 2 then b:SetPoint("BOTTOMRIGHT", -8, 8) else b:SetPoint("BOTTOMRIGHT", -8, 8 + 22 + 3) end
		Tex(b, "BACKGROUND", 0, { 13 / 255, 11 / 255, 9 / 255 }, 0.88):SetAllPoints()
		b.edge = K and K.Edge and K.Edge(b, "BORDER", 0, C.zbEdge, 0)
		b.icon = b:CreateTexture(nil, "ARTWORK") b.icon:SetSize(14, 14) b.icon:SetPoint("CENTER")
		Atlas(b.icon, which == "in" and "common-icon-zoomin" or "common-icon-zoomout", which == "in" and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
		b:SetScript("OnEnter", function(self) if self.edge then self.edge:SetColor(C.btnEdge) end Tip(self, function(t) t:AddLine(which == "in" and "Zoom in" or "Zoom out", 1, 1, 1) end) end)
		b:SetScript("OnLeave", function(self) if self.edge then self.edge:SetColor(C.zbEdge) end HideTip() end)
		b:SetScript("OnClick", Guard(function() Wm.ZoomAt(which == "in" and M.NOTCH or 1 / M.NOTCH, VW / 2, VH / 2) end))
		P.zoom[which] = b
	end

	-- the side: floors, then the bosses
	local side = CreateFrame("Frame", "SpookieUIDungeonMapSide", win)
	side:SetPoint("TOPLEFT", VW, -(HEAD + 2))
	side:SetSize(SIDE, VH)
	side:SetClipsChildren(true)
	side:EnableMouseWheel(true)
	Tex(side, "BACKGROUND", 0, C.side):SetAllPoints()
	local ln = Tex(side, "BORDER", 0, C.line) ln:SetPoint("TOPLEFT") ln:SetPoint("BOTTOMLEFT") ln:SetWidth(1)
	P.side = side
	P.list = CreateFrame("Frame", nil, side)
	P.list:SetPoint("TOPLEFT") P.list:SetSize(SIDE, VH)
	side:SetScript("OnMouseWheel", Guard(function(_, delta) Wm.ScrollSide(delta) end))

	-- map input
	vp:SetScript("OnMouseWheel", Guard(function(self, delta)
		local x, y = Wm.CursorInMap()
		Wm.ZoomAt(delta > 0 and M.NOTCH or 1 / M.NOTCH, x, y)
	end))
	vp:SetScript("OnMouseDown", Guard(function(_, button) if button == "LeftButton" then Wm.DragStart() end end))
	vp:SetScript("OnMouseUp", Guard(function(_, button) if button == "LeftButton" then Wm.DragStop() end end))
	win:SetScript("OnHide", function()
		HideTip()
		Wm.DragStop(true)
		if P.menu then P.menu:Hide() end
		-- (Escape: the place and zoom kept; a preview is over)
		Remember()
		if S.preview then S.preview = nil combat = InCombatLockdown and InCombatLockdown() or false end
	end)
end

--------------------------------------------------------------------------------
-- The view: canvas scale and place
--------------------------------------------------------------------------------

local Reposition, Edges
local function ApplyView()
	local v = S.view
	P.canvas:SetScale(math.max(0.01, v.z))
	P.canvas:ClearAllPoints()
	P.canvas:SetPoint("TOPLEFT", P.vp, "TOPLEFT", VW / 2 / v.z - v.cx, -(VH / 2 / v.z - v.cy))
	Edges()
	Reposition()
end

function Wm.CursorInMap()
	local x, y = GetCursorPosition()
	local s = P.vp:GetEffectiveScale()
	local l, t = Plain(P.vp:GetLeft(), "number") or 0, Plain(P.vp:GetTop(), "number") or 0
	return x / s - l, t - y / s
end

function Remember()
	if S.preview or not S.key then return end
	local views = Settings().dmViews
	if type(views) ~= "table" then views = {} Settings().dmViews = views end
	views[S.key] = { floor = S.floor, z = S.view.z, cx = S.view.cx, cy = S.view.cy }
end

local Settle
-- A glide of the view to (z1, cx1, cy1); clicked: the player's own (it moves in combat too).
local function Glide(z1, cx1, cy1, seconds, clicked, done)
	local v = S.view
	local z0, x0, y0 = v.z, v.cx, v.cy
	S.gliding = true
	Run(P.canvas, "view", seconds, function(p)
		v.z, v.cx, v.cy = z0 + (z1 - z0) * p, x0 + (cx1 - x0) * p, y0 + (cy1 - y0) * p
		ApplyView()
	end, function()
		S.gliding = false
		v.z, v.cx, v.cy = z1, cx1, cy1
		ApplyView()
		Settle()
		Remember()
		if done then done() end
	end, OUT, clicked)
end
Wm.Glide = Glide

function Wm.ZoomAt(f, sx, sy)
	if not S.d then return end
	local z1, cx1, cy1 = M.ZoomAt(S.view, f, sx, sy, S.minZ)
	Glide(z1, cx1, cy1, M.T.zoom, true)
end

-- Drag: 1:1, then a 300 ms coast.
local drag
function Wm.DragStart()
	if not S.d then return end
	Stop(P.canvas, "view")
	local x, y = Wm.CursorInMap()
	drag = { x = x, y = y, cx = S.view.cx, cy = S.view.cy, moved = false, t = GetTime(), vx = 0, vy = 0 }
	P.vp:SetScript("OnUpdate", Guard(function()
		if not drag then return end
		local nx, ny = Wm.CursorInMap()
		local dx, dy = nx - drag.x, ny - drag.y
		if math.abs(dx) + math.abs(dy) > 3 then drag.moved = true end
		local now = GetTime()
		local dt = math.max(0.001, now - drag.t)
		local cx, cy = drag.cx - dx / S.view.z, drag.cy - dy / S.view.z
		drag.vx, drag.vy = (cx - S.view.cx) / dt, (cy - S.view.cy) / dt
		drag.t = now
		S.view.cx, S.view.cy = cx, cy
		ApplyView()
	end))
end
function Wm.DragStop(quiet)
	if not P.vp then return end
	P.vp:SetScript("OnUpdate", nil)
	local d = drag
	drag = nil
	if not d or quiet then return end
	if not d.moved then
		-- a click on the empty map: the card and the menu close
		if S.sel then Wm.Select(nil) end
		if P.menu and P.menu:IsShown() then Wm.Menu(false) end
		return
	end
	local speed = math.sqrt(d.vx ^ 2 + d.vy ^ 2) * S.view.z
	if speed > 20 and not Reduced() then
		Glide(S.view.z, S.view.cx + d.vx * 0.11, S.view.cy + d.vy * 0.11, M.T.coast, true)
	else
		Settle()
		Remember()
	end
end

--------------------------------------------------------------------------------
-- The pictures
--------------------------------------------------------------------------------

local function TexPool(name, parent)
	return Pool(name, function() local t = parent:CreateTexture(nil, "ARTWORK") return t end)
end

local function SubLevel(i, n) return math.max(-8, math.min(7, math.floor((i - 1) / math.max(1, n) * 16) - 8)) end

-- Every floor's pictures: the floor you look at muted, the others grey behind; low rooms first.
local function PaintFloors()
	local d = S.d
	local under, cur, other = TexPool("under", P.under), TexPool("cur", P.cur), TexPool("other", P.other)
	Begin(under) Begin(cur) Begin(other)
	for i, p in ipairs(d.under) do
		local t = Take(under)
		t:SetTexture(p.file)
		t:SetDrawLayer("BACKGROUND", SubLevel(i, #d.under))
		t:SetDesaturation(0.58)
		t:SetVertexColor(0.74, 0.74, 0.74)
		PlacePiece(t, p, P.canvas)
		t:Show()
	end
	local n = #d.rooms
	for i, room in ipairs(d.rooms) do
		local mine = room.floor == S.floor
		for _, p in ipairs(room.pieces) do
			local t = Take(mine and cur or other)
			t:SetTexture(p.file)
			t:SetDrawLayer("ARTWORK", SubLevel(i, n))
			if mine then
				t:SetDesaturation(room.lava and 0.5 or 0.58)
				local v = room.lava and 0.5 or 0.74
				t:SetVertexColor(v, v, v)
			else
				t:SetDesaturated(true)
				t:SetVertexColor(0.5, 0.5, 0.5)
			end
			PlacePiece(t, p, P.canvas)
			t:Show()
		end
	end
	Finish(under) Finish(cur) Finish(other)
end

-- The lit room on a light group g (built anew each time it lights).
local EDGE_DIRS = 8
local function LightUp(g, rooms, last)
	-- (one pool per kind and frame, each with its own count: switching lit <-> "Last known" reuses, never adds)
	g.pools = g.pools or {}
	for _, pool in pairs(g.pools) do for _, o in ipairs(pool.list) do o:Hide() end pool.used = 0 end
	-- (a mask works only on textures of its own frame: a reused piece must be of the same kind and frame)
	local function Get(kind, parent)
		local id = kind .. (parent == g.edges and "e" or "c")
		local pool = g.pools[id]
		if not pool then pool = { list = {}, used = 0 } g.pools[id] = pool end
		pool.used = pool.used + 1
		local o = pool.list[pool.used]
		if not o then
			if kind == "mask" then o = parent:CreateMaskTexture() else o = parent:CreateTexture(nil, "ARTWORK") end
			pool.list[pool.used] = o
		end
		return o
	end
	g.edgeList = {}
	for _, room in ipairs(rooms) do
		for _, p in ipairs(room.pieces) do
			for k = 0, 2 * EDGE_DIRS - 1 do
				local mask = Get("mask", g.edges)
				mask:SetTexture(p.file, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
				local flat = Get("tex", g.edges)
				flat:SetDrawLayer("ARTWORK", 0)
				if last then flat:SetColorTexture(0.66, 0.58, 0.42, 1) else flat:SetColorTexture(1, 0.77, 0.37, 1) end
				flat:SetAlpha(k >= EDGE_DIRS and (last and 0.55 * 0.32 or 0.32) or (last and 0.55 or 1))
				if flat.GetNumMaskTextures and flat:GetNumMaskTextures() > 0 then flat:RemoveMaskTexture(flat:GetMaskTexture(1)) end
				flat:AddMaskTexture(mask)
				flat:Show() mask:Show()
				g.edgeList[#g.edgeList + 1] = { flat = flat, mask = mask, p = p, k = k }
			end
			if not last then
				local copy = Get("tex", g.copies)
				copy:SetTexture(p.file) copy:SetDrawLayer("ARTWORK", 1) copy:SetBlendMode("BLEND")
				copy:SetDesaturation(0.38) copy:SetVertexColor(1, 1, 1) copy:SetAlpha(1)
				PlacePiece(copy, p, P.canvas) copy:Show()
				local add = Get("tex", g.copies)
				add:SetTexture(p.file) add:SetDrawLayer("ARTWORK", 2) add:SetBlendMode("ADD")
				add:SetDesaturation(0) add:SetVertexColor(1, 1, 1) add:SetAlpha(0.16)
				PlacePiece(add, p, P.canvas) add:Show()
				local wmask = Get("mask", g.copies)
				wmask:SetTexture(p.file, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
				PlacePiece(wmask, p, P.canvas) wmask:Show()
				local wash = Get("tex", g.copies)
				wash:SetColorTexture(1, 0.62, 0.23, 1) wash:SetDrawLayer("ARTWORK", 3) wash:SetBlendMode("ADD") wash:SetAlpha(0.12)
				if wash.GetNumMaskTextures and wash:GetNumMaskTextures() > 0 then wash:RemoveMaskTexture(wash:GetMaskTexture(1)) end
				wash:AddMaskTexture(wmask)
				PlacePiece(wash, p, P.canvas, 0, 0, 1.5) wash:Show()
			end
		end
	end
	g.copies:SetShown(not last)
end

-- The edge's width stays 1.6 / 3.2 units on screen at every zoom.
function Edges(force)
	local g = P.lit and P.lit[P.litCur]
	if not (g and g.edgeList) then return end
	local z = S.view.z
	-- (they depend on the zoom only: a pan moves the canvas, not them)
	if not force and g.edgeZ == z then return end
	g.edgeZ = z
	for _, e in ipairs(g.edgeList) do
		local a = (e.k % EDGE_DIRS) * (2 * math.pi / EDGE_DIRS)
		local s = (e.k >= EDGE_DIRS and 3.2 or 1.6) / z
		local dx, dy = math.cos(a) * s, math.sin(a) * s
		PlacePiece(e.mask, e.p, P.canvas, dx, dy)
		PlacePiece(e.flat, e.p, P.canvas, dx, dy, 1.5)
	end
end

local function Breathe()
	local g = P.lit[P.litCur]
	local on = g and g:IsShown() and not S.lastKnown and not InFight() and not Reduced() and S.here ~= nil and not S.outside
	for _, x in ipairs(P.lit) do
		if x == g and on then if not x.ag:IsPlaying() then x.ag:Play() end else x.ag:Stop() x.edges:SetAlpha(1) end
	end
end
Wm.Breathe = Breathe

-- Lights the room you stand in (now: at once; else the old light out 200 ms, the new in 280 ms).
local function Light(now)
	local old = P.lit[P.litCur]
	local rooms = (S.outside or not S.here) and {} or M.LitRooms(S.d, S.here, S.floor)
	if old:IsShown() then
		if now or Reduced() or InFight() then old:Hide() old.ag:Stop()
		else
			local from = old:GetAlpha()
			Run(old, "light", M.T.lightOut, function(p) old:SetAlpha(from * (1 - p)) end, function() old:Hide() old.ag:Stop() end, IN)
		end
	end
	P.litCur = 3 - P.litCur
	local g = P.lit[P.litCur]
	Stop(g, "light")
	if #rooms == 0 then g:Hide() g.edgeList = nil Breathe() return end
	LightUp(g, rooms, S.lastKnown)
	g:SetAlpha(now and 1 or 0)
	g:Show()
	Edges(true)
	if not now then Run(g, "light", M.T.lightIn, function(p) g:SetAlpha(p) end) end
	Breathe()
end
Wm.Light = Light

--------------------------------------------------------------------------------
-- The overlay: pins, marks, names
--------------------------------------------------------------------------------

local function NBadge(parent)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(19, 19)
	local K = Kit()
	local function D(size, color, sub)
		local t = f:CreateTexture(nil, "OVERLAY", nil, sub)
		t:SetTexture("Interface\\AddOns\\SpookieUI\\Media\\Textures\\Disc64.png") -- (smooth: docs/tools/make-smooth-art.py)
		t:SetSize(size, size) t:SetPoint("CENTER") t:SetVertexColor(color[1], color[2], color[3])
		return t
	end
	f.e = D(19, C.nbEdge, 1) f.b = D(17, { 0, 0, 0 }, 2) f.i = D(15, C.nbBg, 3)
	f.t = Font(f, 10, C.gold, "OVERLAY") f.t:SetDrawLayer("OVERLAY", 4) f.t:SetPoint("CENTER", 0.5, 0)
	return f
end

local pinCount = 0
local function NewPin()
	local K = Kit()
	pinCount = pinCount + 1
	local b = CreateFrame("Button", "SpookieUIDungeonMapPin" .. pinCount, P.ov) -- (named: docs/tools/uisim scenario "dungeonmap")
	b:SetSize(30, 30)
	b.hl = b:CreateTexture(nil, "BACKGROUND", nil, -3)
	b.hl:SetTexture(MEDIA .. "Soft.png") b.hl:SetSize(42, 42) b.hl:SetPoint("CENTER") b.hl:SetVertexColor(1, 0.84, 0.43) b.hl:SetAlpha(0)
	b.hlO = { a = 0, apply = function(o) b.hl:SetAlpha(o.a) end }
	if K and K.Portrait then
		b.face = K.Portrait(b, 24)
		b.face:SetPoint("CENTER", -0.5, 0.8)
	end
	b.top = CreateFrame("Frame", nil, b) b.top:SetAllPoints() b.top:SetFrameLevel(b:GetFrameLevel() + 8)
	-- your quest on this boss: 17 units, 7 / 6 past the upper right
	b.q = b.top:CreateTexture(nil, "OVERLAY") b.q:SetSize(17, 17) b.q:SetPoint("TOPRIGHT", b, "TOPRIGHT", 7, 6)
	b.nb = NBadge(b.top) b.nb:SetPoint("TOPRIGHT", b, "TOPRIGHT", 7, 7) b.nb:Hide()
	b:SetScript("OnEnter", Guard(function(self) Wm.Hot(self.boss and self.boss.name) Wm.PinTip(self) end))
	b:SetScript("OnLeave", Guard(function() Wm.Hot(nil) HideTip() end))
	b:SetScript("OnClick", Guard(function(self) if self.boss then Wm.GoTo(self.boss.name) end end))
	return b
end

local function Face(face, b, room, killed)
	if not face then return end
	local K, Wn = Kit(), ns.DungeonWindow
	if Wn and Wn.Picture and face.picFor ~= b then Wn.Picture(face, b) face.picFor = b end
	local wc = ns.DungeonWindow and ns.DungeonWindow.C
	local ring = room and C.roomRing or (killed and (wc and wc.dead or C.dead)) or (b.rare and (wc and wc.rare or C.rare)) or (wc and wc.ring or C.gold)
	face.ringC.r, face.ringC.g, face.ringC.b = ring[1], ring[2], ring[3]
	face.ringC.apply(face.ringC)
	face.cO.a = killed and 0 or 1
	face.cO.apply(face.cO)
	face.ckO.a = killed and 1 or 0
	face.ckO.apply(face.ckO)
	face.star:SetShown(b.rare == true and not killed)
	if face.d1 then face.d1:SetShown(not room) end
end

local function NewMark()
	local b = CreateFrame("Button", nil, P.ov)
	b.icon = b:CreateTexture(nil, "ARTWORK") b.icon:SetAllPoints()
	b.ct = Font(b, 11, C.white, "OVERLAY", "OUTLINE") b.ct:SetPoint("LEFT", b, "RIGHT", 2, 0)
	b.nb = NBadge(b) b.nb:SetPoint("TOPRIGHT", b, "TOPRIGHT", 7, 7) b.nb:Hide()
	b:SetScript("OnEnter", Guard(function(self) self.icon:SetVertexColor(1.3, 1.3, 1.3) Wm.MarkTip(self) end))
	b:SetScript("OnLeave", Guard(function(self) self.icon:SetVertexColor(1, 1, 1) HideTip() end))
	b:SetScript("OnClick", Guard(function(self) if self.mark and self.mark.t == "pass" then Wm.SetFloor(self.mark.other, true) end end))
	return b
end

local function NewLabel()
	local f = CreateFrame("Frame", nil, P.ov)
	f:SetSize(1, 1)
	f:EnableMouse(false)
	f.t = Font(f, 11, C.gold, "OVERLAY", "OUTLINE") f.t:SetPoint("TOPLEFT")
	f.s = Font(f, 10, C.sub, "OVERLAY", "OUTLINE") f.s:SetPoint("TOPLEFT", f.t, "BOTTOMLEFT", 0, 0)
	return f
end

-- During a glide or a drag: everything rides on its world anchor at its fixed offset.
function Reposition()
	for _, e in ipairs(E) do
		local x, y = M.ToScreen(S.view, e.wx, e.wy)
		e.frame:ClearAllPoints()
		e.frame:SetPoint(e.point or "CENTER", P.ov, "TOPLEFT", x + e.ox, -(y + e.oy))
	end
	if P.card and P.card:IsShown() and P.cardAt then
		local x, y = M.ToScreen(S.view, P.cardAt[1], P.cardAt[2])
		P.card:ClearAllPoints()
		P.card:SetPoint("TOPLEFT", P.ov, "TOPLEFT", x + P.cardOff[1], -(y + P.cardOff[2]))
	end
end

-- What stands on the map, laid out anew (a zoom, drag or floor change settled). Things that stay glide 150 ms to their
-- new place, new ones fade in 120 ms.
function Settle()
	if not (S.d and win and win:IsShown()) then return end
	local was = {}
	for _, e in ipairs(E) do was[e.key] = { e.frame:GetLeft(), e.frame:GetTop() } end
	local pk = picks[S.key .. ":" .. S.floor] or {}
	local st = { floor = S.floor, here = (not S.outside) and S.here or nil, lastKnown = S.lastKnown, view = S.view, dead = Dead }
	placed = M.Layout(S.d, S.bosses, st, { quests = S.quests }, Measure, pk)
	picks[S.key .. ":" .. S.floor] = placed.picks
	local pinPool = Pool("pin", NewPin)
	local markPool = Pool("mark", NewMark)
	local labelPool = Pool("label", NewLabel)
	Begin(pinPool) Begin(markPool) Begin(labelPool)
	wipe(E)
	for _, m in ipairs(placed.marks) do
		local b = Take(markPool)
		b.mark = m
		local size = m.t == "chest" and 20 or m.t == "quest" and 22 or m.t == "in" and 28 or 21
		b:SetSize(size, m.t == "pass" and 20 or size)
		if m.t == "chest" then Atlas(b.icon, "vignetteloot", "Interface\\Icons\\INV_Box_01")
		elseif m.t == "in" then Atlas(b.icon, "dungeon", "Interface\\Minimap\\Dungeon")
		elseif m.t == "pass" then Atlas(b.icon, m.up and "poi-door-up" or "poi-door-down", "Interface\\Minimap\\Vehicle-HammerGold")
		else Atlas(b.icon, QUEST_ICON[m.qq.kind] or QUEST_ICON.kill, nil) end
		b.icon:SetVertexColor(1, 1, 1)
		b.ct:SetText(m.ct or "")
		b.ct:SetShown(m.ct ~= nil)
		b.nb:SetShown((m.extra or 0) > 0)
		if (m.extra or 0) > 0 then b.nb.t:SetText("+" .. m.extra) end
		b:EnableMouse(true)
		b:Show()
		E[#E + 1] = { frame = b, key = "m" .. m.t .. math.floor(m.x + 0.5) .. "," .. math.floor(m.y + 0.5), wx = m.x, wy = m.y, ox = m.px - m.sx, oy = m.py - m.sy }
	end
	for _, p in ipairs(placed.pins) do
		local b = Take(pinPool)
		b.boss, b.pin = p.b, p
		b:SetSize(30, 30)
		if b.face then b.face:Size(24) end
		b:SetAlpha(1)
		b:EnableMouse(true)
		local killed = Dead(p.b)
		Face(b.face, p.b, p.room, killed)
		local q = p.q
		local showQ = q and not killed and (q.have or 0) < (q.need or 1)
		if showQ then Atlas(b.q, QUEST_ICON[q.kind] or QUEST_ICON.kill, nil) end
		b.q:SetShown(showQ and true or false)
		local n = (p.more and #p.more or 0) + (p.extra or 0)
		b.nb:SetShown(n > 0)
		if n > 0 then b.nb.t:SetText("+" .. n) end
		b.hlO.a = (S.hover == p.b.name or S.sel == p.b.name) and 1 or 0
		b.hlO.apply(b.hlO)
		b:Show()
		E[#E + 1] = { frame = b, key = "p" .. p.b.name, wx = p.x, wy = p.y, ox = p.px - p.sx, oy = p.py - p.sy }
	end
	-- a boss's other places, small, while you point at it (or it is chosen)
	local altBoss = S.alts
	if altBoss then
		for _, b in ipairs(S.bosses) do
			if b.name == altBoss and b.place.alts and b.place.floor == S.floor then
				for _, a in ipairs(b.place.alts) do
					if (a[3] or b.place.floor) == S.floor then
						local pin = Take(pinPool)
						pin.boss, pin.pin = b, nil
						Face(pin.face, b, false, false) -- (the mock-up's .pin.alt: the portrait alone, never the killed look)
						pin.q:Hide() pin.nb:Hide()
						pin.hlO.a = 0 pin.hlO.apply(pin.hlO)
						-- (20 units, the portrait 15.9: the mock-up's .pin.alt)
						pin:SetSize(20, 20)
						if pin.face then pin.face:Size(16) end
						pin:SetAlpha(0.85)
						pin:EnableMouse(false)
						pin:Show()
						E[#E + 1] = { frame = pin, key = "a" .. a[1] .. "," .. a[2], wx = a[1], wy = a[2], ox = 0, oy = 0, alt = true }
					end
				end
			end
		end
	end
	for _, l in ipairs(placed.labels) do
		local f = Take(labelPool)
		f.label = l
		if l.kind == "room" then
			f.t:SetFont(FONT, l.size, "OUTLINE")
			local c = S.lastKnown and C.last or C.room
			f.t:SetTextColor(c[1], c[2], c[3])
			f.t:SetText(l.text)
			f.s:SetText("")
			E[#E + 1] = { frame = f, point = "TOPLEFT", key = "room", wx = l.wx, wy = l.wy, ox = l.x - l.sx, oy = l.y - l.sy }
		else
			f.t:SetFont(FONT, 11, "OUTLINE")
			local c = l.cls == "dead" and C.dead or l.cls == "rare" and C.rare or C.gold
			if S.hover == l.text then c = C.white end
			f.t:SetTextColor(c[1], c[2], c[3])
			f.t:SetText(l.text)
			f.s:SetText(l.sub or "")
			f.s:SetShown(l.sub ~= nil)
			local p = l.pin
			E[#E + 1] = { frame = f, point = "TOPLEFT", key = "l" .. l.text, boss = l.text, wx = p.x, wy = p.y, ox = l.x - p.sx, oy = l.y - p.sy }
		end
		f:SetSize(l.w, l.h)
		f:Show()
	end
	Finish(pinPool) Finish(markPool) Finish(labelPool)
	Reposition()
	-- motion: what stayed glides from where it was, new things fade in
	if not Reduced() and not InFight() and next(was) then
		local movers = {} -- (one shared tween moves them all, one Reposition a frame)
		for _, e in ipairs(E) do
			local w = was[e.key]
			local f = e.frame
			if not w then
				f:SetAlpha(0)
				Run(f, "fade", M.T.fadeIn, function(p) f:SetAlpha((e.alt and 0.85 or 1) * p) end)
			else
				local nl, nt = f:GetLeft(), f:GetTop()
				local dx, dy = (Plain(w[1], "number") or 0) - (Plain(nl, "number") or 0), (Plain(w[2], "number") or 0) - (Plain(nt, "number") or 0)
				if math.abs(dx) + math.abs(dy) > 0.6 then movers[#movers + 1] = { e = e, ox = e.ox, oy = e.oy, dx = dx, dy = dy } end
			end
		end
		if #movers > 0 then
			Run(P.ov, "settle", M.T.settle, function(p)
				for _, m in ipairs(movers) do m.e.ox, m.e.oy = m.ox + m.dx * (1 - p), m.oy - m.dy * (1 - p) end
				Reposition()
			end, function()
				for _, m in ipairs(movers) do m.e.ox, m.e.oy = m.ox, m.oy end
				Reposition()
			end)
		end
	end
	if P.card and P.card:IsShown() and S.sel then Wm.PlaceCard(true) end
end
Wm.Settle = function() Settle() end

--------------------------------------------------------------------------------
-- Tooltips
--------------------------------------------------------------------------------

function Wm.PinTip(self)
	local b = self.boss
	if not b then return end
	Tip(self, function(t)
		local c = b.rare and C.rare or C.gold
		t:AddLine(b.name, c[1], c[2], c[3])
		local at = KilledAt(b)
		if at then t:AddLine("Killed " .. date("%H:%M", at), C.cardMute[1], C.cardMute[2], C.cardMute[3])
		elseif b.rare then t:AddLine("Rare", C.cardMute[1], C.cardMute[2], C.cardMute[3]) end
		if b.place.roomOnly and b.place.room then t:AddLine("Somewhere in " .. b.place.room, C.cardMute[1], C.cardMute[2], C.cardMute[3]) end
		if b.place.alts then t:AddLine(("Stands at one of %d places"):format(#b.place.alts + 1), C.cardMute[1], C.cardMute[2], C.cardMute[3]) end
		local p = self.pin
		if p and p.more then for _, name in ipairs(p.more) do t:AddLine("+ " .. name, 1, 1, 1) end end
		if p and (p.extra or 0) > 0 then t:AddLine(("+ %d %s here"):format(p.extra, p.extra == 1 and "mark" or "marks"), 1, 1, 1) end
		t:AddLine("Click: show its loot", C.mute[1], C.mute[2], C.mute[3])
	end)
end

function Wm.MarkTip(self)
	local m = self.mark
	if not m then return end
	local d = S.d
	Tip(self, function(t)
		if m.t == "pass" then
			t:AddLine(("%s to floor %d"):format(m.up and "Up" or "Down", m.other), C.gold[1], C.gold[2], C.gold[3])
			t:AddLine(d.floors[m.other] and d.floors[m.other].name or "", 1, 1, 1)
			t:AddLine("Click: show that floor", C.mute[1], C.mute[2], C.mute[3])
		elseif m.t == "chest" then
			t:AddLine(m.m.name or "Chest", C.gold[1], C.gold[2], C.gold[3])
			if (m.m.n or 1) > 1 then t:AddDoubleLine("Here", tostring(m.m.n), 1, 1, 1, 1, 1, 1) end
		elseif m.t == "in" then
			t:AddLine("Entrance", C.gold[1], C.gold[2], C.gold[3])
		else
			t:AddLine(m.qq.q or "", C.gold[1], C.gold[2], C.gold[3])
			t:AddDoubleLine(m.qq.what or "", ("%d/%d"):format(m.qq.have or 0, m.qq.need or 1), 1, 1, 1, 1, 1, 1)
			if m.qq.from then t:AddLine("from " .. m.qq.from, C.mute[1], C.mute[2], C.mute[3]) end
		end
		if (m.extra or 0) > 0 then t:AddLine(("+ %d more here"):format(m.extra), 1, 1, 1) end
	end)
end

--------------------------------------------------------------------------------
-- The side: floors, then the bosses in kill order
--------------------------------------------------------------------------------

local function SideRow(kind)
	local b = CreateFrame("Button", nil, P.list)
	b:SetSize(SIDE, kind == "floor" and M.ROW_FLOOR or M.ROW_BOSS)
	b.hov = Tex(b, "BACKGROUND", 1, C.row, 0.1) b.hov:SetAllPoints() b.hov:Hide()
	b.text = Font(b, 12, C.white)
	b.tag = Font(b, 11, C.mute)
	b.tag:SetPoint("RIGHT", -10, 0)
	if kind == "floor" then
		b.num = CreateFrame("Frame", nil, b) b.num:SetSize(18, 18) b.num:SetPoint("LEFT", 10, 0)
		Tex(b.num, "BACKGROUND", 0, C.numBg):SetAllPoints()
		local K = Kit()
		b.num.edge = K and K.Edge and K.Edge(b.num, "BORDER", 0, C.zbEdge, 0)
		b.num.t = Font(b.num, 11, C.soft) b.num.t:SetPoint("CENTER", 0.5, 0)
		b.text:SetPoint("LEFT", 40, 0) -- (one text column with the boss rows: spec.md "text x 40")
		b.text:SetPoint("RIGHT", b.tag, "LEFT", -8, 0)
		b.text:SetJustifyH("LEFT")
		b.tag:SetTextColor(C.warm[1], C.warm[2], C.warm[3])
		b:SetScript("OnEnter", function(self) self.hov:Show() end)
		b:SetScript("OnLeave", function(self) self.hov:Hide() end)
		b:SetScript("OnClick", Guard(function(self) Wm.SetFloor(self.floor, true) end))
	else
		local K = Kit()
		b.pinF = CreateFrame("Frame", nil, b) b.pinF:SetSize(22, 22) b.pinF:SetPoint("LEFT", 10, 0)
		if K and K.Portrait then b.face = K.Portrait(b.pinF, 16) b.face:SetPoint("CENTER", -0.3, 0.6) end
		b.none = b.pinF:CreateTexture(nil, "ARTWORK") b.none:SetSize(15, 15) b.none:SetPoint("CENTER") Atlas(b.none, "vignetteloot", nil) b.none:Hide()
		b.text:SetPoint("LEFT", 40, 0)
		b.qi = b:CreateTexture(nil, "OVERLAY") b.qi:SetSize(15, 15) b.qi:SetPoint("RIGHT", -10, 0)
		b:SetScript("OnEnter", Guard(function(self) self.hov:Show() Wm.Hot(self.boss and self.boss.name) end))
		b:SetScript("OnLeave", Guard(function(self) self.hov:Hide() Wm.Hot(nil) end))
		b:SetScript("OnClick", Guard(function(self) if self.boss then Wm.GoTo(self.boss.name) end end))
	end
	return b
end

local function SelBar(parent, h)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(SIDE, h)
	Tex(f, "BACKGROUND", 2, C.row, 0.17):SetAllPoints()
	local l = Tex(f, "BACKGROUND", 3, C.selEdge) l:SetPoint("TOPLEFT") l:SetPoint("BOTTOMLEFT") l:SetWidth(2)
	f.o = { y = 0, a = 0, apply = function(o) f:ClearAllPoints() f:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -o.y) f:SetAlpha(o.a) end }
	f:EnableMouse(false)
	return f
end

local function Section(y, text)
	local fs = P.sections[text]
	if not fs then
		fs = Font(P.list, 11, C.soft)
		P.sections[text] = fs
	end
	fs:ClearAllPoints()
	fs:SetPoint("TOPLEFT", 10, -(y + 8 + 4))
	fs:SetText(text)
	fs:Show()
	return y + 28
end

local function DrawSide(now)
	local d = S.d
	P.sections = P.sections or {}
	for _, fs in pairs(P.sections) do fs:Hide() end
	local floorPool = Pool("floorRow", function() return SideRow("floor") end)
	local bossPool = Pool("bossRow", function() return SideRow("boss") end)
	Begin(floorPool) Begin(bossPool)
	local y = 0
	P.floorBar = P.floorBar or SelBar(P.list, M.ROW_FLOOR)
	P.bossBar = P.bossBar or SelBar(P.list, M.ROW_BOSS)
	P.floorRows = {}
	if #d.floors > 1 then
		y = Section(y, "Floors")
		P.floorsTop = y
		for i, f in ipairs(d.floors) do
			local r = Take(floorPool)
			r.floor = i
			r:ClearAllPoints() r:SetPoint("TOPLEFT", 0, -y)
			r.num.t:SetText(tostring(i))
			-- 12, else 11, else two lines of 11 (the mock-up's .s11 / .two), in the room the row has beside "You"
			local room = SIDE - 40 - 10 - 34
			local size = Measure(f.name, 12) > room and 11 or 12
			r.text:SetFont(FONT, size, "")
			local two = Measure(f.name, 11) > room
			r.text:SetWordWrap(two)
			if r.text.SetMaxLines then r.text:SetMaxLines(two and 2 or 1) end
			r.text:SetText(f.name)
			r:Show()
			P.floorRows[i] = r
			y = y + M.ROW_FLOOR
		end
		P.floorBar:Show()
	else
		P.floorBar:Hide()
	end
	y = Section(y, "Bosses")
	P.killHead = P.killHead or Font(P.list, 11, C.white)
	P.killIcon = P.killIcon or P.list:CreateTexture(nil, "OVERLAY")
	P.killIcon:SetSize(12, 12)
	Atlas(P.killIcon, "common-icon-checkmark", "Interface\\RaidFrame\\ReadyCheck-Ready")
	P.killHead:ClearAllPoints() P.killHead:SetPoint("TOPRIGHT", P.list, "TOPLEFT", SIDE - 10, -(y - 28 + 8 + 4))
	P.killIcon:ClearAllPoints() P.killIcon:SetPoint("RIGHT", P.killHead, "LEFT", -4, 0)
	P.killHead:Show() P.killIcon:Show()
	P.bossesTop = y
	P.bossRows = {}
	for i, b in ipairs(S.bosses) do
		local r = Take(bossPool)
		r.boss = b
		r:ClearAllPoints() r:SetPoint("TOPLEFT", 0, -y)
		r.text:SetText(b.name)
		r:Show()
		P.bossRows[i] = r
		y = y + M.ROW_BOSS
	end
	Finish(floorPool) Finish(bossPool)
	P.listH = y + 8
	P.list:SetHeight(math.max(VH, P.listH))
	S.scroll = math.max(0, math.min(S.scroll or 0, P.listH - VH))
	P.list:ClearAllPoints() P.list:SetPoint("TOPLEFT", 0, S.scroll)
	Wm.UpdateSide(now)
end

function Wm.ScrollSide(delta)
	if not P.listH then return end
	local step = M.ROW_BOSS * 2
	S.scroll = math.max(0, math.min((S.scroll or 0) - delta * step, math.max(0, P.listH - VH)))
	P.list:ClearAllPoints() P.list:SetPoint("TOPLEFT", 0, S.scroll)
end

function Wm.UpdateSide(now)
	local d = S.d
	if not d then return end
	local you = (not S.outside) and S.youFloor or nil
	for i, r in ipairs(P.floorRows or {}) do
		local on = i == S.floor
		local c = on and C.gold or C.soft
		r.num.t:SetTextColor(c[1], c[2], c[3])
		if r.num.edge then r.num.edge:SetColor(on and C.btnEdge or C.zbEdge) end
		r.tag:SetText(i == you and "You" or "")
	end
	if P.floorRows and #P.floorRows > 0 then
		local o = P.floorBar.o
		local to = P.floorsTop + (S.floor - 1) * M.ROW_FLOOR
		if now or o.a == 0 then o.y = to o.a = 1 o.apply(o) else
			local from = o.y
			o.a = 1
			Run(P.floorBar, "bar", M.T.bar, function(p) o.y = from + (to - from) * p o.apply(o) end, nil, OUT, true)
		end
	end
	local selIndex
	for i, r in ipairs(P.bossRows or {}) do
		local b = r.boss
		local killed = Dead(b)
		if S.sel == b.name then selIndex = i end
		local c = killed and C.deadRow or (b.rare and C.rareRow or C.white)
		r.text:SetTextColor(c[1], c[2], c[3])
		local none = b.place.none
		r.tag:SetText(none and "Spot unknown" or "")
		r.tag:SetTextColor(C.mute[1], C.mute[2], C.mute[3])
		local q = b.id and S.quests and S.quests.boss and S.quests.boss[b.id]
		local showQ = q and not killed and (q.have or 0) < (q.need or 1)
		-- (a long name beside "Spot unknown" keeps its whole name: the row's quest mark gives way, as in the mock-up's
		-- Alcaz Prison; the pin and the card still show the quest)
		if showQ and none and 40 + Measure(b.name, 11) + 6 + Measure("Spot unknown", 10) + 4 + 15 + 10 > SIDE then showQ = false end
		if showQ then Atlas(r.qi, QUEST_ICON[q.kind] or QUEST_ICON.kill, nil) end
		r.qi:SetShown(showQ and true or false)
		r.tag:ClearAllPoints()
		if showQ then r.tag:SetPoint("RIGHT", r.qi, "LEFT", -4, 0) else r.tag:SetPoint("RIGHT", -10, 0) end
		-- the name ends before its tag or quest mark (a long name is cut, never under "Spot unknown")
		r.text:ClearAllPoints()
		r.text:SetPoint("LEFT", 40, 0)
		if none then r.text:SetPoint("RIGHT", r.tag, "LEFT", -6, 0)
		elseif showQ then r.text:SetPoint("RIGHT", r.qi, "LEFT", -4, 0)
		else r.text:SetPoint("RIGHT", -10, 0) end
		r.text:SetJustifyH("LEFT")
		-- (a name that would not fit beside its tag takes 11, as the floor rows do; only then is it cut)
		-- (still too long at 11: the tag at 10, so the name stays whole; read from the row's own strings, as the hidden
		-- meter came out 3 short live on Tidemistress Ca'zass)
		local function Fits(nameSize, tagSize)
			-- (the text set again after the font: the width is measured for the font it was set with - the self-test of
			-- 2026-12-18 still found Tidemistress Ca'zass cut, 115 for 118, after 0.99.544 read it straight after SetFont)
			r.text:SetFont(FONT, nameSize, "")
			r.text:SetText(b.name)
			r.tag:SetFont(FONT, tagSize, "")
			r.tag:SetText(none and "Spot unknown" or "")
			local nw = r.text.GetUnboundedStringWidth and Plain(r.text:GetUnboundedStringWidth(), "number") or Measure(b.name, nameSize)
			local tw = 0
			if none then tw = (r.tag.GetUnboundedStringWidth and Plain(r.tag:GetUnboundedStringWidth(), "number") or Measure("Spot unknown", tagSize)) + 6 end
			return 40 + nw + tw + (showQ and 19 or 0) + 10 <= SIDE
		end
		if not Fits(12, 11) and not Fits(11, 11) and not Fits(11, 10) then Fits(10, 10) end
		Face(r.face, b, false, killed)
		r.hov:SetShown(S.hover == b.name)
	end
	local o = P.bossBar.o
	if selIndex then
		local to = P.bossesTop + (selIndex - 1) * M.ROW_BOSS
		if now or o.a == 0 then o.y = to o.a = 1 o.apply(o) else
			local from = o.y
			Run(P.bossBar, "bar", M.T.bar, function(p) o.y = from + (to - from) * p o.apply(o) end, nil, OUT, true)
		end
	else
		o.a = 0 o.apply(o)
	end
	local text, killed, total = M.KilledText(S.bosses, Dead)
	P.killHead:SetText(text)
	local v = total > 0 and killed / total or 0
	if now then P.prO.v = v P.prO.apply(P.prO) else
		local from = P.prO.v
		Run(P.prFill, "pr", 0.28, function(p) P.prO.v = from + (v - from) * p P.prO.apply(P.prO) end)
	end
end

--------------------------------------------------------------------------------
-- Hover, the card, choosing
--------------------------------------------------------------------------------

function Wm.Hot(name)
	if not S.d then return end
	local was = S.hover
	S.hover = name
	-- a boss with other places shows them small while you point at it
	local b
	for _, x in ipairs(S.bosses) do if x.name == name then b = x break end end
	local alts = (b and b.place.alts and b.place.floor == S.floor) and name or S.altsFixed
	if alts ~= S.alts then S.alts = alts Settle() end
	for _, e in ipairs(E) do
		local f = e.frame
		if f.hlO and f.boss and f.pin then
			local to = (f.boss.name == name or f.boss.name == S.sel) and 1 or 0
			if f.hlO.a ~= to then Run(f, "hl", M.T.hover, function(p) f.hlO.a = (to == 1) and p or (1 - p) f.hlO.apply(f.hlO) end, nil, OUT, true) end
		elseif f.label and f.label.kind == "boss" then
			local l = f.label
			local c = l.text == name and C.white or (l.cls == "dead" and C.dead or l.cls == "rare" and C.rare or C.gold)
			f.t:SetTextColor(c[1], c[2], c[3])
		end
	end
	for _, r in ipairs(P.bossRows or {}) do r.hov:SetShown(r.boss.name == name or r:IsMouseOver()) end
	-- another floor's boss lights that floor's row
	local peek = b and b.place.floor and b.place.floor ~= S.floor and not b.place.none and b.place.floor or nil
	for i, r in ipairs(P.floorRows or {}) do r.hov:SetShown(i == peek or r:IsMouseOver()) end
	if was ~= name then return true end
end

local function BuildCard()
	local K = Kit()
	local c = CreateFrame("Frame", "SpookieUIDungeonMapCard", P.vp)
	c:SetWidth(212)
	c:SetFrameLevel(P.ov:GetFrameLevel() + 40)
	c:EnableMouse(true)
	if K and K.Shadow then K.Shadow(c, 0.8) end
	if K and K.Plate then local pl = K.Plate(c, C.card) pl.o:Hide() else Tex(c, "BACKGROUND", 0, C.card):SetAllPoints() end
	c.pic = c:CreateTexture(nil, "ARTWORK")
	c.pic:SetPoint("TOPLEFT") c.pic:SetPoint("TOPRIGHT") c.pic:SetHeight(92)
	c.picBg = Tex(c, "BORDER", 0, { 0.1, 0.08, 0.055 }) c.picBg:SetAllPoints(c.pic)
	c.name = Font(c, 14, C.gold)
	c.name:SetPoint("TOPLEFT", 9, -(92 + 7))
	c.lines = {}
	c.loot = {}
	c:Hide()
	c:HookScript("OnHide", function(self)
		self.boss = nil
	end)
	P.card = c
end

local function CardLine(i)
	local c = P.card
	local l = c.lines[i]
	if l then return l end
	l = { icon = c:CreateTexture(nil, "OVERLAY"), text = Font(c, 11, C.cardMute), value = Font(c, 11, C.white) }
	l.icon:SetSize(14, 14)
	l.text:SetPoint("LEFT", l.icon, "RIGHT", 5, 0)
	l.value:SetPoint("LEFT", l.text, "RIGHT", 4, 0)
	c.lines[i] = l
	return l
end

-- A loot row (report 20261217-214845: "..."): the icon, then the item's name in its
-- quality's colour, as the game's own loot lists show them; the whole row shows the item's tooltip.
local LOOT_W = 212 - 18
local function LootCell(i)
	local c = P.card
	local b = c.loot[i]
	if b then return b end
	b = CreateFrame("Button", nil, c)
	b:SetSize(LOOT_W, 22)
	b.hl = Tex(b, "BACKGROUND", 0, { 1, 1, 1 }, 0.06) b.hl:SetAllPoints() b.hl:Hide()
	b.q = Tex(b, "BORDER", 0, C.white) b.q:SetSize(20, 20) b.q:SetPoint("LEFT", 0, 0)
	b.k = Tex(b, "BORDER", 1, { 0, 0, 0 }) b.k:SetPoint("TOPLEFT", b.q, "TOPLEFT", 1, -1) b.k:SetPoint("BOTTOMRIGHT", b.q, "BOTTOMRIGHT", -1, 1)
	b.icon = b:CreateTexture(nil, "ARTWORK") b.icon:SetPoint("TOPLEFT", b.k, "TOPLEFT", 0, 0) b.icon:SetPoint("BOTTOMRIGHT", b.k, "BOTTOMRIGHT", 0, 0)
	b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	b.name = Font(b, 11, C.white)
	b.name:SetPoint("LEFT", b.q, "RIGHT", 6, 0)
	b.name:SetWidth(LOOT_W - 26)
	b.name:SetJustifyH("LEFT")
	b.name:SetWordWrap(true)
	b.name:SetMaxLines(2)
	b:SetScript("OnEnter", Guard(function(self)
		self.hl:Show()
		Tip(self, function(t) if self.id then t:SetItemByID(self.id) end end)
	end))
	b:SetScript("OnLeave", function(self) self.hl:Hide() HideTip() end)
	c.loot[i] = b
	return b
end

-- Names not in the client's cache yet: asked for through the game's item loader (Item:ContinueOnItemLoad), and the
-- card drawn again when each comes (report 20261217-233422: the names stayed "..." waiting on GET_ITEM_INFO_RECEIVED).
local asked = {}
local function WaitForName(id)
	if asked[id] then return end
	local item = Item and Item.CreateFromItemID and Item:CreateFromItemID(id)
	if not (item and item.ContinueOnItemLoad) then return end
	asked[id] = true
	item:ContinueOnItemLoad(Guard(function()
		asked[id] = nil
		local c = P.card
		if c and c:IsShown() and c.boss then Wm.RefreshCard() end
	end))
end

-- The card: picture, name, state, your quest, loot as item icons; 8 right of the pin's name, kept 8 inside the map.
local function ShowCard(name, now)
	if not P.card then BuildCard() end
	local c = P.card
	local b
	for _, x in ipairs(S.bosses) do if x.name == name then b = x break end end
	if not b then c:Hide() return end
	c.boss = name
	-- picture: the creature itself through the portrait camera (report 20261217-214833: the portrait picture, a band of a
	-- small texture stretched to the card, was "..."); the models that camera shows badly - the run window's
	-- NO_PORTRAIT, Lord Incendius among them - framed whole
	c.pic:Hide()
	local display = type(b.display) == "number" and b.display > 0 and b.display or nil
	local Mo = ns.DungeonWindowModel
	local framed = display and Mo and Mo.NO_PORTRAIT and Mo.NO_PORTRAIT[display]
	if c.model then c.model:Hide() end
	if c.face then c.face:Hide() end
	if display and not framed then
		if not c.face then
			c.face = CreateFrame("PlayerModel", nil, c)
			c.face:SetPoint("TOPLEFT") c.face:SetPoint("TOPRIGHT") c.face:SetHeight(92)
		end
		c.face:Show()
		pcall(c.face.SetDisplayInfo, c.face, display)
		pcall(c.face.SetPortraitZoom, c.face, 1)
	elseif framed then
		c.pic:Hide()
		if not c.model then
			c.model = CreateFrame("PlayerModel", nil, c)
			c.model:SetPoint("TOPLEFT") c.model:SetPoint("TOPRIGHT") c.model:SetHeight(92)
		end
		c.model:Show()
		pcall(c.model.SetDisplayInfo, c.model, display)
		if ns.ModelFit and ns.ModelFit.Attach then pcall(ns.ModelFit.Attach, c.model) end
	end
	local col = b.rare and C.rare or C.gold
	c.name:SetTextColor(col[1], col[2], col[3])
	c.name:SetText(b.name)
	local y = 92 + 7 + 17
	local n = 0
	local function Line(icon, text, value, color, valueColor)
		n = n + 1
		local l = CardLine(n)
		l.icon:ClearAllPoints() l.icon:SetPoint("TOPLEFT", 9, -(y + 3))
		if icon then Atlas(l.icon, icon, nil) l.icon:Show() l.text:ClearAllPoints() l.text:SetPoint("LEFT", l.icon, "RIGHT", 5, 0)
		else l.icon:Hide() l.text:ClearAllPoints() l.text:SetPoint("TOPLEFT", 9, -(y + 3)) end
		local tc = color or C.cardMute
		l.text:SetTextColor(tc[1], tc[2], tc[3])
		l.text:SetText(text)
		local vc = valueColor or C.white
		l.value:SetTextColor(vc[1], vc[2], vc[3])
		l.value:SetText(value or "")
		l.text:Show() l.value:Show()
		y = y + 18
	end
	local at = KilledAt(b)
	if at then Line("common-icon-checkmark", "Killed " .. (S.preview and S.preview.times and S.preview.times[b.name] or date("%H:%M", at)))
	elseif b.rare then Line("vignettekill", "Rare") end
	if b.place.roomOnly and b.place.room then Line(nil, "Somewhere in " .. b.place.room) end
	if b.place.alts then Line(nil, ("Stands at one of %d places"):format(#b.place.alts + 1)) end
	if b.place.none then Line(nil, "Spot unknown") end
	local q = b.id and S.quests and S.quests.boss and S.quests.boss[b.id]
	if q then
		local done = (q.have or 0) >= (q.need or 1)
		Line(QUEST_ICON[q.kind] or QUEST_ICON.kill, q.what or "", ("%d/%d"):format(q.have or 0, q.need or 1), C.white, done and C.ok or C.white)
	end
	for i = n + 1, #c.lines do c.lines[i].icon:Hide() c.lines[i].text:Hide() c.lines[i].value:Hide() end
	-- loot: a row each (icon, name in the quality's colour), 10 at most
	local items = {}
	for _, it in ipairs(b.items or {}) do if type(it) == "table" and it.id and #items < 10 then items[#items + 1] = it.id end end
	y = y + 4
	for i, id in ipairs(items) do
		local cell = LootCell(i)
		cell.id = id
		local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(id)
		cell.icon:SetTexture(icon or 134400)
		local quality = C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
		local qc = C.quality[Plain(quality, "number") or 1] or C.white
		cell.q:SetColorTexture(qc[1], qc[2], qc[3], 1)
		local itemName = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
		itemName = Plain(itemName, "string")
		if not itemName then WaitForName(id) end
		cell.name:SetText(itemName or "...")
		cell.name:SetTextColor(qc[1], qc[2], qc[3])
		local h = math.max(22, math.ceil(cell.name:GetStringHeight() or 13) + 6)
		cell:SetHeight(h)
		cell:ClearAllPoints()
		cell:SetPoint("TOPLEFT", 9, -y)
		cell:Show()
		y = y + h + 1
	end
	for i = #items + 1, #c.loot do c.loot[i]:Hide() end
	c:SetHeight(y + 9)
	-- its place: beside the pin's name, else left of the pin
	local at2
	if b.place.x and b.place.floor == S.floor then at2 = { b.place.x, b.place.y }
	elseif b.place.room then
		local list = M.HereRooms(S.d, b.place.room, b.place.floor)
		if #list > 0 then local big = list[1] for _, r in ipairs(list) do if r.area > big.area then big = r end end at2 = { big.cx, big.cy } end
	end
	P.cardAt = at2
	c:Show()
	Wm.PlaceCard(now)
	if not now then
		c:SetAlpha(0)
		Run(c, "show", M.T.card, function(p) c:SetAlpha(p) c:SetScale(0.96 + 0.04 * p) end, function() c:SetScale(1) end, OUT, true)
	else
		c:SetAlpha(1) c:SetScale(1)
	end
end

-- The shown card again, where it is (an item's name came in).
function Wm.RefreshCard()
	local c = P.card
	if c and c:IsShown() and c.boss then ShowCard(c.boss, true) end
end

function Wm.PlaceCard()
	local c = P.card
	if not (c and c:IsShown()) then return end
	local at = P.cardAt
	if not at then
		P.cardOff = nil
		c:ClearAllPoints()
		c:SetPoint("TOPLEFT", P.ov, "TOPLEFT", VW - 220, -10)
		return
	end
	local x, y = M.ToScreen(S.view, at[1], at[2])
	local right = x + 22
	for _, e in ipairs(E) do
		if e.boss == S.sel and e.frame:IsShown() then
			local lx = x + e.ox + (e.frame:GetWidth() or 0)
			right = math.max(right, lx + 8)
		end
	end
	local L, T = right, y - 46
	if L + 212 > VW - 8 then L = x - 22 - 212 end
	local h = c:GetHeight() or 200
	T = math.max(8, math.min(VH - h - 8, T))
	P.cardOff = { L - x, T - y }
	c:ClearAllPoints()
	c:SetPoint("TOPLEFT", P.ov, "TOPLEFT", L, -T)
end

local function HideCard(now)
	local c = P.card
	if not (c and c:IsShown()) then return end
	if now then c:Hide() return end
	local from = c:GetAlpha()
	Run(c, "show", M.T.cardOut, function(p) c:SetAlpha(from * (1 - p)) end, function() c:Hide() end, IN, true)
end

function Wm.Select(name, now)
	S.sel = name
	if name then ShowCard(name, now) else HideCard(now) end
	Wm.UpdateSide(now)
	Settle()
end

-- Click a boss (a pin or a row): the floor fades over, the map glides to it, then the card.
function Wm.GoTo(name)
	local b
	for _, x in ipairs(S.bosses) do if x.name == name then b = x break end end
	if not b then return end
	HideCard(true)
	S.sel = name
	if b.place.none or not b.place.floor then Wm.UpdateSide() Settle() ShowCard(name) return end
	if b.place.floor ~= S.floor then Wm.SetFloor(b.place.floor, true, true) end
	Wm.UpdateSide()
	local x, y = b.place.x, b.place.y
	if not x and b.place.room then
		local list = M.HereRooms(S.d, b.place.room, b.place.floor)
		if #list > 0 then local big = list[1] for _, r in ipairs(list) do if r.area > big.area then big = r end end x, y = big.cx, big.cy end
	end
	if not x then ShowCard(name) Settle() return end
	local z1 = math.max(S.view.z, 1.1)
	z1 = M.Clamp(z1, S.minZ)
	Glide(z1, x + 100 / z1, y + 20 / z1, M.T.glide, true, function() if S.sel == name then ShowCard(name) end end)
end

-- A floor shown (a row, a stairs mark, a boss on it). byHand: the player's pick, kept until the room name says another.
function Wm.SetFloor(floor, byHand, quiet)
	if not (S.d and S.d.floors[floor]) or floor == S.floor then return end
	S.floor = floor
	if byHand then S.hand = true end
	local fit, minZ = M.Fit(S.d, floor)
	S.minZ = minZ
	PaintFloors()
	-- 350 ms cross-fade: the new floor comes up over the grey ones; zoom and place untouched
	P.cur:SetAlpha(0)
	Run(P.cur, "floor", M.T.floorFade, function(p) P.cur:SetAlpha(p) end, nil, OUT, byHand)
	Light(false)
	Wm.UpdateSide()
	if not quiet then Settle() end
	Remember()
end

--------------------------------------------------------------------------------
-- The dungeon menu
--------------------------------------------------------------------------------

local function BuildMenu()
	local m = CreateFrame("Frame", "SpookieUIDungeonMapMenu", win)
	m:SetSize(226, 12 * 22 + 40)
	m:SetFrameLevel(win:GetFrameLevel() + 60)
	m:EnableMouse(true)
	m:EnableMouseWheel(true)
	m.bg = m:CreateTexture(nil, "BACKGROUND")
	if HasAtlas("common-dropdown-bg") then
		m.bg:SetAtlas("common-dropdown-bg")
		m.bg:SetPoint("TOPLEFT", -10, 3) m.bg:SetPoint("BOTTOMRIGHT", 10, -3)
		m.bg:SetAlpha(0.925)
	else
		m.bg:SetAllPoints() m.bg:SetColorTexture(C.menu[1], C.menu[2], C.menu[3], 0.96)
	end
	m.rows = {}
	m.offset = 0
	m:SetScript("OnMouseWheel", Guard(function(_, delta) Wm.MenuScroll(delta) end))
	m:Hide()
	P.menu = m
end

local MENU_ROWS, MENU_ROW = 12, 22
local function MenuRow(i)
	local m = P.menu
	local r = m.rows[i]
	if r then return r end
	r = CreateFrame("Button", nil, m)
	r:SetSize(206, MENU_ROW)
	r:SetPoint("TOPLEFT", 10, -(8 + (i - 1) * MENU_ROW))
	r.hl = Tex(r, "BACKGROUND", 0, C.row, 0.22) r.hl:SetAllPoints() r.hl:Hide()
	r.text = Font(r, 12, C.white) r.text:SetPoint("LEFT", 6, 0)
	r:SetScript("OnEnter", function(self) if self.key then self.hl:Show() end end)
	r:SetScript("OnLeave", function(self) self.hl:Hide() end)
	r:SetScript("OnClick", Guard(function(self) if self.key then Wm.Menu(false) Wm.Open(self.key) end end))
	m.rows[i] = r
	return r
end

local function DrawMenu()
	local m = P.menu
	local list = M.Menu((not S.outside) and S.hereKey or nil)
	m.list = list
	m.offset = math.max(0, math.min(m.offset or 0, #list - MENU_ROWS))
	for i = 1, MENU_ROWS do
		local row = list[i + m.offset]
		local r = MenuRow(i)
		if row then
			r.key = row.key
			if row.head then
				r.text:SetFont(FONT, 11, "") r.text:SetTextColor(C.soft[1], C.soft[2], C.soft[3]) r.text:SetText(row.head)
			else
				r.text:SetFont(FONT, 12, "")
				local c = row.here and C.gold or C.white
				r.text:SetTextColor(c[1], c[2], c[3])
				r.text:SetText(row.name)
			end
			r:Show()
		else
			r:Hide()
		end
	end
	m:SetHeight(math.min(MENU_ROWS, #list) * MENU_ROW + 16)
end

function Wm.MenuScroll(delta)
	if not (P.menu and P.menu.list) then return end
	P.menu.offset = math.max(0, math.min((P.menu.offset or 0) - delta, #P.menu.list - MENU_ROWS))
	DrawMenu()
end

function Wm.Menu(on)
	if not win then return end
	if not P.menu then BuildMenu() end
	local m = P.menu
	if on then
		DrawMenu()
		m:ClearAllPoints()
		m:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -30)
		m:Show()
		m:SetAlpha(0)
		Run(m, "show", M.T.menu, function(p) m:SetAlpha(p) m:ClearAllPoints() m:SetPoint("TOPLEFT", win, "TOPLEFT", 8, -30 + 4 * (1 - p)) end, nil, OUT, true)
		Atlas(P.dd.t, "common-dropdown-a-button-hover", nil)
	else
		m:Hide()
		Atlas(P.dd.t, "common-dropdown-a-button", nil)
	end
end

--------------------------------------------------------------------------------
-- Showing a dungeon
--------------------------------------------------------------------------------

local function PaintHeader()
	local key = S.key
	local banners = ns.DungeonWindow and ns.DungeonWindow.Banners or {}
	local art = P.ban
	local ej = (banners.ej or {})[key] or ({ mc = "MoltenCore", ony = "OnyxiasLair", bwl = "BlackwingLair", zg = "ZulGurub", aq20 = "RuinsofAhnQiraj", aq40 = "TempleofAhnQiraj" })[key]
	art:Show()
	if ej and art:SetTexture("Interface\\EncounterJournal\\UI-EJ-BACKGROUND-" .. ej) ~= false then
		-- the picture is 350 wide from x 16 in its 512 file; the 980 x 32 band round 38 % of its height
		local k = W / 350
		local top = ((banners.ejY or {})[key] or 200) + 10
		art:SetTexCoord(16 / 512, 366 / 512, top / 512, (top + HEAD / k) / 512)
		return
	end
	local file = (banners.loading or {})[key]
	if file and art:SetTexture(file) ~= false then
		local v = (HEAD / W) * (16 / 9)
		art:SetTexCoord(0, 1, 0.38 - v / 2, 0.38 + v / 2)
		return
	end
	art:Hide()
end

-- A kept view still on its floor: its middle inside the floor's rooms.
local function Sane(d, floor, view)
	if type(view.cx) ~= "number" or type(view.cy) ~= "number" then return false end
	local x0, y0, x1, y1 = M.FloorBox(d, floor)
	return view.cx >= x0 and view.cx <= x1 and view.cy >= y0 and view.cy <= y1
end

-- Shows a dungeon: on the remembered floor and view, else the floor you stand on, centred on the lit room.
local function Mount(key)
	local d = M.Data(key)
	if not d then return false end
	local changed = S.key ~= key
	S.key, S.d = key, d
	S.bosses = M.Bosses(key)
	S.quests = Quests(d, S.bosses)
	S.alts, S.altsFixed = nil, nil
	if changed then S.sel = nil S.scroll = 0 S.hand = false if P.card then P.card:Hide() end end
	local inside = (not S.outside) and S.hereKey == key
	S.youFloor = inside and S.track and S.track.floor or nil
	S.here = inside and S.track and S.track.here or nil
	S.lastKnown = inside and S.track and S.track.lastKnown or false
	if S.preview then S.here, S.lastKnown, S.youFloor = S.preview.here, S.preview.lastKnown or false, S.preview.youFloor end
	local remembered = not S.preview and type(Settings().dmViews) == "table" and Settings().dmViews[key]
	local floor = (S.preview and S.preview.floor) or (remembered and remembered.floor) or S.youFloor
	if inside and S.youFloor and not S.hand and not S.preview then floor = S.youFloor end
	if not (floor and d.floors[floor]) then
		local lastKill = M.FloorOfLastKill(S.bosses, KilledAt)
		floor = lastKill or 1
	end
	S.floor = floor
	local fit, minZ, fx, fy = M.Fit(d, floor)
	S.minZ, S.fit = minZ, fit
	local v = S.view
	if S.preview and S.preview.view then
		v.z, v.cx, v.cy = S.preview.view(d, fit, minZ, fx, fy)
	elseif remembered and remembered.z and not inside and Sane(d, floor, remembered) then
		-- (only looking in from outside: inside, the map opens on the floor's whole view or your room - report
		-- 20261217-230521, "the map opens somewhere random": a view kept from before the map's layout changed)
		v.z, v.cx, v.cy = M.Clamp(remembered.z, minZ), remembered.cx, remembered.cy
	else
		v.z, v.cx, v.cy = fit, fx, fy
		local lit = M.LitRooms(d, S.here, floor)
		if #lit > 0 then v.z = math.max(fit, math.min(1.05, M.ZMAX)) v.cx, v.cy = M.Centre(lit) end
	end
	P.name:SetText(M.NameOf(key))
	PaintHeader()
	PaintFloors()
	P.cur:SetAlpha(1)
	DrawSide(true)
	ApplyView()
	Light(true)
	wipe(E)
	Settle()
	if P.menu then P.menu:Hide() end
	return true
end
Wm.Mount = Mount

local function Placed()
	local pt = not S.preview and Settings().dmPoint
	win:ClearAllPoints()
	if type(pt) == "table" and pt.x and pt.y then win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pt.x, pt.y)
	else win:SetPoint("CENTER", UIParent, "CENTER", 0, 20) end
end

-- Opens the window on a dungeon (fade + 6 up, 200 ms); M inside an instance opens it on the floor you stand on.
function Wm.Open(key)
	Build()
	-- (a real open ends a preview: where you are comes from the module again)
	if S.preview then
		S.preview = nil
		combat = InCombatLockdown and InCombatLockdown() or false
		local hk, track = nil, nil
		if ns.DungeonMap and ns.DungeonMap.Here then hk, track = ns.DungeonMap.Here() end
		S.hereKey, S.track, S.outside = hk, track, hk == nil
	end
	if not Mount(key) then return false end
	if not win:IsShown() then
		Placed()
		win:Show()
		local pt = { win:GetPoint(1) }
		win:SetAlpha(0)
		Run(win, "show", M.T.open, function(p)
			win:SetAlpha(p)
			if pt[1] then win:ClearAllPoints() win:SetPoint(pt[1], pt[2], pt[3], pt[4], (pt[5] or 0) - 6 * (1 - p)) end
		end, nil, OUT, true)
		Settle()
	end
	return true
end

-- Closes it (140 ms, a fade only). toWorld: the world map button's click took the player to Blizzard's map.
function Wm.Close(toWorld)
	if not (win and win:IsShown()) then return end
	Wm.toWorld = toWorld and true or false
	HideTip()
	if P.menu then P.menu:Hide() end
	Remember()
	local from = win:GetAlpha()
	Run(win, "show", M.T.close, function(p) win:SetAlpha(from * (1 - p)) end, function()
		win:Hide()
		win:SetAlpha(1)
		-- (a closed preview is over: M opens the real map next)
		if S.preview then S.preview = nil combat = InCombatLockdown and InCombatLockdown() or false end
	end, IN, true)
end

function Wm.Toggle(key)
	if win and win:IsShown() then Wm.Close() return end
	if key then Wm.Open(key) end
end

function Wm.Shown() return win ~= nil and win:IsShown() end
function Wm.Frame() return win end
function Wm.Parts() return P end
function Wm.State() return S end
function Wm.Placed() return placed end
function Wm.Elements() return E end

--------------------------------------------------------------------------------
-- Where you are (the module feeds it)
--------------------------------------------------------------------------------

-- The tracker's answer for this instance changed: light the new room (old light out, new in, its name glides from the
-- old name; the map follows only when the lit room would leave the view, never during a drag; in combat all at once).
function Wm.Where(hereKey, track, outside)
	S.hereKey, S.track, S.outside = hereKey, track, outside and true or false
	-- left the instance with the window open: no light, no "You" (the map itself stays)
	if win and win:IsShown() and not S.preview and S.d and S.key ~= hereKey and (S.here or S.youFloor) then
		S.here, S.youFloor, S.lastKnown, S.hand = nil, nil, false, false
		Light(true)
		Wm.UpdateSide()
		Settle()
		return
	end
	if not (win and win:IsShown() and S.key == hereKey and not S.preview) then return end
	local oldName
	for _, e in ipairs(E) do if e.key == "room" then oldName = { e.frame:GetLeft(), e.frame:GetTop() } end end
	S.here, S.lastKnown = track.here, track.lastKnown
	if track.floor and track.floor ~= S.youFloor then
		S.youFloor = track.floor
		S.hand = false
		if track.floor ~= S.floor then
			S.floor = track.floor
			S.minZ = select(2, M.Fit(S.d, S.floor))
			PaintFloors()
			P.cur:SetAlpha(0)
			Run(P.cur, "floor", M.T.floorFade, function(p) P.cur:SetAlpha(p) end)
		end
	end
	Light(false)
	Wm.UpdateSide()
	Settle()
	-- the name glides from where the old one stood
	if oldName and oldName[1] then
		for _, e in ipairs(E) do
			if e.key == "room" then
				local f = e.frame
				local dx, dy = (Plain(oldName[1], "number") or 0) - (Plain(f:GetLeft(), "number") or 0), (Plain(oldName[2], "number") or 0) - (Plain(f:GetTop(), "number") or 0)
				local ox, oy = e.ox, e.oy
				Run(f, "settle", M.T.nameGlide, function(p) e.ox, e.oy = ox + dx * (1 - p), oy - dy * (1 - p) Reposition() end, function() e.ox, e.oy = ox, oy Reposition() end)
			end
		end
	end
	-- follow: only when the lit room would leave the view, never during a drag
	local lit = M.LitRooms(S.d, S.here, S.floor)
	if #lit > 0 and not drag and not InFight() then
		local x0, y0, x1, y1 = M.Box(lit)
		local ax, ay = M.ToScreen(S.view, x0, y0)
		local bx, by = M.ToScreen(S.view, x1, y1)
		if ax < 20 or ay < 20 or bx > VW - 20 or by > VH - 20 then
			local cx, cy = M.Centre(lit)
			Glide(S.view.z, cx, cy, M.T.follow, false)
		end
	end
end

-- Kills, quests, combat: drawn again in place.
function Wm.Refresh()
	if not (win and win:IsShown() and S.d) then return end
	S.quests = Quests(S.d, S.bosses)
	Wm.UpdateSide()
	Settle()
	if S.sel and P.card and P.card:IsShown() then ShowCard(S.sel, true) end
end

function Wm.InFight() return InFight() end -- (docs/harness/dungeonmap.lua: the flag after the module turns off)

function Wm.SetCombat(on)
	combat = on and true or false
	if win and win:IsShown() then Breathe() end
end

--------------------------------------------------------------------------------
-- The preview (/spookie dungeonmap <state>, docs/tools/uisim scenario "dungeonmap"): the mock-up's own states, with the
-- mock-up's made-up run (who is dead, where you stand, your quests). Nothing is stored.
--------------------------------------------------------------------------------

local SCENE = {
	brd = { floor = 2, here = "The Grim Guzzler", z = 1.05,
		dead = { "High Interrogator Gerstahn", "Lord Roccor", "Houndmaster Grebmar", "Ring of Law", "Pyromancer Loregrain", "Bael'Gar", "General Angerforge", "Golem Lord Argelmach" },
		quests = { { boss = "Emperor Dagran Thaurissan", q = "The Royal Rescue", what = "Emperor Dagran Thaurissan slain", have = 0, need = 1, kind = "kill" },
			{ boss = "Lord Incendius", q = "Disharmony of Fire", what = "Tablet of Kurniya", have = 0, need = 1, kind = "loot" },
			{ boss = "Golem Lord Argelmach", q = "The Rise of the Machines", what = "Head of Argelmach", have = 1, need = 1, kind = "loot" },
			{ at = { 190.3, -1170.2, 2 }, q = "The Rise of the Machines", what = "Intact Elemental Core", from = "Molten War Golem", have = 3, need = 10, kind = "loot" },
			{ at = { 356.4, -802.9, 2 }, q = "The Heart of the Mountain", what = "The Heart of the Mountain", have = 0, need = 1, kind = "use" },
			{ boss = "Ribbly Screwspigot", q = "Ribbly Screwspigot", what = "Ribbly's Head", have = 0, need = 1, kind = "loot" } } },
	wc = { floor = 1, here = "Pit of Fangs", z = 0.66, dx = 210, dy = 30, dead = { "Lady Anacondra" },
		quests = { { boss = "Lady Anacondra", q = "Leaders of the Fang", what = "Gem of Anacondra", have = 1, need = 1, kind = "loot" },
			{ boss = "Lord Cobrahn", q = "Leaders of the Fang", what = "Gem of Cobrahn", have = 0, need = 1, kind = "loot" },
			{ boss = "Lord Pythas", q = "Leaders of the Fang", what = "Gem of Pythas", have = 0, need = 1, kind = "loot" },
			{ boss = "Lord Serpentis", q = "Leaders of the Fang", what = "Gem of Serpentis", have = 0, need = 1, kind = "loot" },
			{ at = { -163.6, 33.2, 1 }, q = "Deviate Hides", what = "Deviate Hide", from = "Deviate Ravager", have = 16, need = 20, kind = "loot" },
			{ at = { -381.3, 27.1, 1 }, q = "Deviate Eradication", what = "Deviate Viper slain", have = 4, need = 7, kind = "kill" },
			{ at = { 31.2, 57.8, 1 }, q = "Deviate Eradication", what = "Deviate Shambler slain", have = 3, need = 7, kind = "kill" } } },
	gnomer = { floor = 4, here = "Tinkers' Court", z = 1.05, dx = 40, dy = -60, dead = { "Viscous Fallout", "Electrocutioner 6000", "Crowd Pummeler 9-60" },
		quests = { { boss = "Mekgineer Thermaplugg", q = "The Grand Betrayal", what = "Mekgineer Thermaplugg slain", have = 0, need = 1, kind = "kill" },
			{ at = { -163.1, 519.3, 1 }, q = "Grime-Encrusted Ring", what = "The Sparklematic 5200", have = 0, need = 1, kind = "use" } } },
	alcaz = { floor = 1, here = "Maximum Security", z = 2.25, dead = { "Overseer Wrex" },
		quests = { { boss = "The Questioner", q = "Free Mason Connery", what = "Ornate Shackle Key", have = 0, need = 1, kind = "loot" },
			{ boss = "Tidemistress Ca'zass", q = "Tidemistress Ca'zass", what = "Ca'zass's Head", have = 0, need = 1, kind = "loot" } } },
}
local KILLED_AT = { ["High Interrogator Gerstahn"] = "20:41", ["Lord Roccor"] = "20:47", ["Houndmaster Grebmar"] = "20:49", ["Ring of Law"] = "20:55",
	["Pyromancer Loregrain"] = "21:02", ["Bael'Gar"] = "21:09", ["General Angerforge"] = "21:16", ["Golem Lord Argelmach"] = "21:22", ["Lady Anacondra"] = "20:51",
	["Viscous Fallout"] = "19:12", ["Electrocutioner 6000"] = "19:24", ["Overseer Wrex"] = "22:04", ["Crowd Pummeler 9-60"] = "19:33" }
Wm.SCENE = SCENE

-- The mock-up's FIG states: key, and what differs.
local STATES = {
	brd = { key = "brd" }, hover = { key = "brd", hover = "Phalanx" }, card = { key = "brd", sel = "Lord Incendius", focus = "Lord Incendius", z = 1.25 },
	floor = { key = "brd", floor = 1, fit = true }, last = { key = "brd", lastKnown = true }, fit = { key = "brd", fit = true },
	combat = { key = "brd", combat = true }, wc = { key = "wc", hover = "Lady Anacondra", alts = "Lady Anacondra" }, gnomer = { key = "gnomer" },
	stairs = { key = "brd", z = 1.45, dx = -60, dy = 40, stairs = true }, alcaz = { key = "alcaz" },
	outside = { key = "wc", outside = true, menu = true, fit = true, none = true },
}
Wm.STATES = STATES

local function PreviewOf(state)
	local s = STATES[state] or STATES.brd
	local sc = SCENE[s.key]
	local bosses = M.Bosses(s.key)
	local d = M.Data(s.key)
	local dead, times = {}, {}
	local t0 = (GetServerTime and GetServerTime() or time()) - 3600
	if not s.none then for i, name in ipairs(sc.dead) do dead[name] = t0 + i * 60 times[name] = KILLED_AT[name] end end
	local quests = { boss = {}, spots = {} }
	for _, q in ipairs(sc.quests or {}) do
		if q.boss then
			for _, b in ipairs(bosses) do if b.name == q.boss and b.id then quests.boss[b.id] = q end end
		elseif q.at then
			quests.spots[#quests.spots + 1] = { q = q.q, what = q.what, from = q.from, have = q.have, need = q.need, kind = q.kind, x = q.at[1], y = q.at[2], floor = q.at[3] }
		end
	end
	local floor = s.floor or sc.floor
	-- (a state that looks at a boss shows its floor: the mock-up's st.focus)
	if s.focus then for _, b in ipairs(bosses) do if b.name == s.focus and b.place.floor then floor = b.place.floor end end end
	return {
		state = state, key = s.key, floor = floor, here = (not s.outside) and sc.here or nil, lastKnown = s.lastKnown or false,
		youFloor = (not s.outside) and sc.floor or nil, dead = dead, times = times, quests = quests, outside = s.outside, combat = s.combat,
		view = function(dd, fit, minZ, fx, fy)
			if s.fit then return fit, fx, fy end
			if s.focus then
				for _, b in ipairs(bosses) do if b.name == s.focus and b.place.x then local z = s.z or 1.2 return z, b.place.x + 100 / z, b.place.y + 20 / z end end
			end
			local z = s.z or sc.z
			local lit = M.HereRooms(dd, sc.here, floor)
			local cx, cy = fx, fy
			if #lit > 0 then cx, cy = M.Centre(lit) end
			local ddx, ddy = s.dx or sc.dx, s.dy or sc.dy
			if ddx then cx, cy = cx + ddx / z, cy + (ddy or 0) / z end
			return z, cx, cy
		end,
		s = s,
	}
end

function Wm.Preview(state)
	if state == nil or state == "off" then
		-- (hidden while still a preview: its view is never remembered as the player's)
		if win and win:IsShown() then win:Hide() end
		S.preview = nil
		combat = InCombatLockdown and InCombatLockdown() or false
		return
	end
	local pv = PreviewOf(state)
	-- each state from its own start: nothing chosen, pointed at or open from the last one
	S.hover, S.sel, S.alts, S.altsFixed = nil, nil, nil, nil
	if P.card then P.card:Hide() end
	if P.menu then P.menu:Hide() end
	HideTip()
	S.preview = pv
	S.outside = pv.outside and true or false
	S.hereKey = (not pv.outside) and pv.key or nil
	combat = pv.combat and true or false
	Build()
	Mount(pv.key)
	if not win:IsShown() then Placed() win:Show() win:SetAlpha(1) end
	Mount(pv.key)
	local s = pv.s
	if s.alts then S.altsFixed = s.alts end
	if s.hover then Wm.Hot(s.hover) end
	if s.sel then Wm.Select(s.sel, true) end
	if s.menu then Wm.Menu(true) end
	Breathe()
	if s.stairs then
		-- (the stairs nearest the middle, as the mock-up's stairTip)
		local best, bd
		for _, e in ipairs(E) do
			local m = e.frame.mark
			if m and m.t == "pass" then
				local dd = (m.px - M.VW / 2) ^ 2 + (m.py - M.VH / 2) ^ 2
				if not bd or dd < bd then best, bd = e.frame, dd end
			end
		end
		if best then Wm.MarkTip(best) end
	end
end
function Wm.Previewing() return S.preview ~= nil end
