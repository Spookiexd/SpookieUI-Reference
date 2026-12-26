-- Paladin seals, the display (2026-12-17; mock-up docs/mockups/paladin-seal-v2, approved that day: "living light,
-- sparks, stars, embers"). Built exactly as the mock-up's parts():
--   the arc      a crescent of light beside your character that drains from the top down over the seal's 30 s: a dark
--                bed, the halo, the body, a hot core and two layers of light that flow inside the crescent's mask
--                (docs/tools/make-paladin-seal-art.js draws them; ADD blend, tinted), a bright tip where the light ends,
--                motes that leave it, small stars that twinkle in it, embers that fall from its end. The last 5 s turn
--                it to ember and make the drained part glow; a fresh seal sends a band of light up it.
--   the column   the seal's icon (the client's own art) with its breathing glow, the seconds above it, three diamonds
--                under it for the stored copies and the copies' 15 s line.
--   the swing    a thin line outside the arc: the time to your next melee hit, a spark at its end, a flash at the hit.
--   next button  the one thing to press now: a big icon with rays, a marching edge and a ring when it comes, its name
--                under it and its key in its corner; two chevrons point at it.
--   Holy Shield  its own pale arc on the other side, four diamonds for its charges, no warning.
-- Truth: the arc and the number come from the cast clock (Seal.lua). The diamonds, the copies' line and, when the copies
-- cannot be read, the swap call are the game's own aura slots (AuraContainer slots on you, filtered by spell id): built
-- once out of combat, the engine shows them and our code never reads them. Nothing takes the mouse.
-- Cost: nothing exists until the module starts (a paladin with it on); one OnUpdate while it shows, at 40 a second.
local _, ns = ...

local M = ns.PaladinSealModel
local S = ns.PaladinSeal
local Guard = ns.Guard("paladin seal display")

local D = {}
ns.PaladinSealDisplay = D

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\PaladinSeal\\"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local FRAME_RATE = 1 / 40
local DECIDE_EVERY = 0.1
local FLOW_FRAMES, FLOW_STEP = 6, 0.4 -- docs/tools/make-paladin-seal-art.js: Flow1..6, 0.4 s apart
-- the halo's fading end: { from, to (s past the light's end), alpha }, alpha at the band's middle of the mock-up's soft
local HALO_BANDS = { { -0.09, -0.05, 0.63 }, { -0.05, -0.01, 0.27 }, { -0.01, 0.03, 0.06 } }

local db
local root               -- on UIParent, at db.point; the character's middle
local panels = {}        -- "sealL", "sealR", "shieldL", "shieldR"
local preview            -- nil, or { mode = "fight" | a still's key, t0 }
local built = false
local nextDecide, call, gate = 0, nil, nil
local current            -- the call on show and since when: { k, since }

local function RGB(c) return c[1] / 255, c[2] / 255, c[3] / 255 end
local WHITE_C = { 255, 255, 255 }

--------------------------------------------------------------------------------
-- A panel: one arc and what stands in it, on one side
--------------------------------------------------------------------------------

local function NewPanel(key, flip, kind)
	local P = { key = key, flip = flip, kind = kind, sparks = {}, rays = {}, dashes = {} }
	local frame = CreateFrame("Frame", nil, root)
	P.frame = frame
	frame:SetSize(1, 1)
	frame:SetPoint("CENTER", root, "CENTER", flip and -M.CXO or M.CXO, M.CYO)
	frame:EnableMouse(false)
	frame:SetAlpha(0)
	frame:Hide()
	P.alpha = 0

	local function X(x) return flip and -x or x end
	P.X = X
	local function Place(region, x, y, w, h)
		region:ClearAllPoints()
		region:SetPoint("CENTER", frame, "CENTER", X(x), y)
		if w then region:SetSize(w, h or w) end
	end
	P.Place = Place
	-- the art's rectangle (x -160..-32, y -128..128 on the left)
	local cx, w, h = (M.TEX_L + M.TEX_R) / 2, M.TEX_R - M.TEX_L, M.TEX_T - M.TEX_B
	local function Art(parent, file, layer, sub, blend)
		local t = parent:CreateTexture(nil, layer, nil, sub)
		t:SetTexture(MEDIA .. file .. ".png")
		t:SetBlendMode(blend or "ADD")
		if flip then t:SetTexCoord(1, 0, 0, 1) end
		Place(t, cx, 0, w, h)
		return t
	end
	local function Clip(level)
		local c = CreateFrame("Frame", nil, frame)
		c:SetClipsChildren(true)
		c:SetFrameLevel(frame:GetFrameLevel() + level)
		return c
	end
	-- a clip frame over the art's whole width, from y0 to y1
	function P.ClipTo(c, y0, y1)
		local x1, x2 = X(M.TEX_L), X(M.TEX_R)
		if x1 > x2 then x1, x2 = x2, x1 end
		if y1 <= y0 + 0.01 then y1 = y0 + 0.01 end
		c:ClearAllPoints()
		c:SetPoint("BOTTOMLEFT", frame, "CENTER", x1, y0)
		c:SetPoint("TOPRIGHT", frame, "CENTER", x2, y1)
	end

	-- the bed and its rim (the unlit part), under all
	P.bed = Art(frame, "ArcBed", "BACKGROUND", 0, "BLEND")
	P.rim = Art(frame, "ArcRim", "BACKGROUND", 1)
	-- the halo reaches a little past the light's end (the mock-up's soft)
	-- the halo fades out over the light's last stretch (the mock-up's soft: (1 - smoothstep(left - .13, left + .075, s))^2),
	-- drawn as the full part and three fading bands, each its own clip
	P.halos = {}
	for i = 1, #HALO_BANDS + 1 do
		local c = Clip(1)
		P.halos[i] = { clip = c, tex = Art(c, "ArcHalo", "BORDER", 0) }
	end
	-- the lit part: body, the flowing light, core
	P.litClip = Clip(2)
	P.body = Art(P.litClip, "ArcBody", "ARTWORK", 0)
	-- the flowing light: six baked moments of it, 0.4 s apart, cross-faded in turn (no mask: drawn in the crescent's shape)
	P.flows = {}
	for i = 1, FLOW_FRAMES do P.flows[i] = Art(P.litClip, "Flow" .. i, "ARTWORK", 1) end
	P.core = Art(P.litClip, "ArcCore", "ARTWORK", 4)
	-- the last seconds: the drained part glows ember
	P.urgeClip = Clip(2)
	P.urgeBody = Art(P.urgeClip, "ArcBody", "ARTWORK", 0)
	P.urgeHalo = Art(P.urgeClip, "ArcHalo", "ARTWORK", 1)

	-- the sprites: the tip, the fresh seal's band, the sparks (a layer of their own above the arc)
	P.fx = CreateFrame("Frame", nil, frame)
	P.fx:SetAllPoints(frame)
	P.fx:SetFrameLevel(frame:GetFrameLevel() + 4)
	local function Sprite(file, sub)
		local t = P.fx:CreateTexture(nil, "OVERLAY", nil, sub or 0)
		t:SetTexture(MEDIA .. file .. ".png")
		t:SetBlendMode("ADD")
		t:Hide()
		return t
	end
	P.Sprite = Sprite
	P.tipGlow, P.tipCore, P.tipStar = Sprite("SoftGlow"), Sprite("SoftCore", 1), Sprite("Star", 2)
	P.flashGlow, P.flashCore = Sprite("SoftGlow"), Sprite("SoftCore", 1)

	-- the column: the icon with its glow, the number
	P.col = CreateFrame("Frame", nil, frame)
	P.col:SetAllPoints(frame)
	P.col:SetFrameLevel(frame:GetFrameLevel() + 6)
	P.iconGlow = P.col:CreateTexture(nil, "BACKGROUND")
	P.iconGlow:SetTexture(MEDIA .. "SoftGlow.png")
	P.iconGlow:SetBlendMode("ADD")
	Place(P.iconGlow, M.MID, 0, M.IC * 2, M.IC * 2)
	P.iconBack = P.col:CreateTexture(nil, "BORDER")
	P.iconBack:SetColorTexture(0.02, 0.016, 0.012, 1)
	Place(P.iconBack, M.MID, 0, M.IC + 3, M.IC + 3)
	P.icon = P.col:CreateTexture(nil, "ARTWORK")
	P.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	Place(P.icon, M.MID, 0, M.IC, M.IC)
	P.edges = D.Edges(P.col, P, M.MID, 0, M.IC)
	P.number = P.col:CreateFontString(nil, "OVERLAY")
	P.number:SetFont(ns.Style.GAME_FONT, 13, "OUTLINE")
	P.number:SetShadowOffset(0, 0)
	Place(P.number, M.MID, M.NUM_Y)

	-- the diamonds: ours unlit under the engine's lit ones; the preview's own lit ones (no aura in a preview)
	local n = kind == "shield" and 4 or 3
	P.pipCount = n
	local pw = n * M.STEP
	local px = M.PIP_X0 - M.STEP / 2 + pw / 2
	local ph = 32 / (64 / pw) -- the strip keeps its texels square
	P.pipRect = { x = px, y = M.PIP_Y, w = pw, h = ph }
	P.pipsDim = P.col:CreateTexture(nil, "BORDER", nil, 1)
	P.pipsDim:SetTexture(MEDIA .. "Pips" .. n .. "Dim.png")
	P.pipsDim:SetVertexColor(1, 0.9, 0.72)
	Place(P.pipsDim, px, M.PIP_Y, pw, ph)
	P.pipsPreview = P.col:CreateTexture(nil, "ARTWORK", nil, 2)
	P.pipsPreview:SetTexture(MEDIA .. "Pips" .. n .. ".png")
	P.pipsPreview:SetBlendMode("ADD")
	P.pipsPreview:Hide()
	P.lifeBack = P.col:CreateTexture(nil, "BORDER")
	P.lifeBack:SetColorTexture(0, 0, 0, 0.75)
	Place(P.lifeBack, M.LIFE_X + M.LIFE_W / 2, M.LIFE_Y - M.LIFE_H / 2, M.LIFE_W, M.LIFE_H)
	P.lifePreview = P.col:CreateTexture(nil, "ARTWORK")
	P.lifePreview:SetTexture(WHITE)
	P.lifeBack:Hide()
	P.lifePreview:Hide()

	if kind == "seal" then
		-- the swing line: its track, the part gone, its spark and the hit's flash
		P.swingTrack = Art(frame, "SwingLine", "BACKGROUND", 2)
		P.swingClip = Clip(3)
		P.swingFill = Art(P.swingClip, "SwingLine", "ARTWORK", 0)
		P.swingDot, P.swingDotCore = Sprite("SoftGlow", 3), Sprite("SoftCore", 4)
		P.hitGlow, P.hitStar = Sprite("SoftGlow", 3), Sprite("Star", 4)
		D.BuildNext(P)
	end
	return P
end

-- The thin edge round an icon (top lighter, bottom darker: the mock-up's gradient), four lines .9 thick.
function D.Edges(parent, P, x, y, n)
	local e = {}
	local half, t = n / 2 + 0.5, 0.9
	for i, spec in ipairs({ { 0, half, n + 2, t }, { 0, -half, n + 2, t }, { -half, 0, t, n + 2 }, { half, 0, t, n + 2 } }) do
		local line = parent:CreateTexture(nil, "ARTWORK", nil, 3)
		line:SetTexture(WHITE)
		P.Place(line, x + spec[1], y + spec[2], spec[3], spec[4])
		e[i] = line
	end
	return e
end
local function PaintEdges(edges, col)
	local top = M.Mix(col, WHITE_C, 0.5)
	local bottom = M.Mix(col, { 0, 0, 0 }, 0.35)
	edges[1]:SetVertexColor(RGB(top))
	edges[2]:SetVertexColor(RGB(bottom))
	for i = 3, 4 do
		local line = edges[i]
		if not (CreateColor and pcall(line.SetGradient, line, "VERTICAL", CreateColor(bottom[1] / 255, bottom[2] / 255, bottom[3] / 255, 0.95), CreateColor(top[1] / 255, top[2] / 255, top[3] / 255, 0.95))) then
			line:SetVertexColor(RGB(col))
		end
	end
end

-- The next button (Lua's): rays, glow, icon, the marching edge, the ring, chevrons, name, key.
function D.BuildNext(P)
	local nx = CreateFrame("Frame", nil, P.frame)
	P.next = nx
	nx:SetSize(1, 1)
	nx:SetFrameLevel(P.frame:GetFrameLevel() + 8)
	nx:Hide()
	local function At(t, x, y, w, h)
		t:ClearAllPoints()
		t:SetPoint("CENTER", nx, "CENTER", P.X(x), y)
		if w then t:SetSize(w, h or w) end
	end
	nx.At = At
	for i = 1, 18 do
		local ray = nx:CreateTexture(nil, "BACKGROUND", nil, 0)
		ray:SetTexture(MEDIA .. "Ray.png")
		ray:SetBlendMode("ADD")
		P.rays[i] = ray
	end
	nx.glow = nx:CreateTexture(nil, "BACKGROUND", nil, 1)
	nx.glow:SetTexture(MEDIA .. "SoftGlow.png")
	nx.glow:SetBlendMode("ADD")
	At(nx.glow, 0, 0, M.NS * 2, M.NS * 2)
	nx.back = nx:CreateTexture(nil, "BORDER")
	nx.back:SetColorTexture(0.02, 0.016, 0.012, 1)
	At(nx.back, 0, 0, M.NS + 3, M.NS + 3)
	nx.icon = nx:CreateTexture(nil, "ARTWORK")
	nx.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	At(nx.icon, 0, 0, M.NS, M.NS)
	nx.edges = {}
	local half = M.NS / 2 + 0.5
	for i, spec in ipairs({ { 0, half, M.NS + 2, 0.9 }, { 0, -half, M.NS + 2, 0.9 }, { -half, 0, 0.9, M.NS + 2 }, { half, 0, 0.9, M.NS + 2 } }) do
		local line = nx:CreateTexture(nil, "ARTWORK", nil, 3)
		line:SetTexture(WHITE)
		At(line, spec[1], spec[2], spec[3], spec[4])
		nx.edges[i] = line
	end
	for i = 1, 8 do
		local dash = nx:CreateTexture(nil, "OVERLAY", nil, 1)
		dash:SetTexture(WHITE)
		dash:SetBlendMode("ADD")
		P.dashes[i] = dash
	end
	nx.ring = nx:CreateTexture(nil, "OVERLAY", nil, 2)
	nx.ring:SetTexture(MEDIA .. "Ring.png")
	nx.ring:SetBlendMode("ADD")
	-- the name, the key and the chevrons stay unscaled by the pop: they hang on the panel
	P.callText = CreateFrame("Frame", nil, P.frame)
	P.callText:SetAllPoints(P.frame)
	P.callText:SetFrameLevel(P.frame:GetFrameLevel() + 9)
	P.callText:Hide()
	P.name = P.callText:CreateFontString(nil, "OVERLAY")
	P.name:SetFont(ns.Style.GAME_FONT, 11, "OUTLINE")
	P.name:SetTextColor(1, 0.878, 0.541)
	P.Place(P.name, M.NAME_X, M.NAME_Y)
	P.keyText = P.callText:CreateFontString(nil, "OVERLAY")
	P.keyText:SetFont(ns.Style.GAME_FONT, 10, "OUTLINE")
	P.keyText:SetTextColor(1, 1, 1)
	P.Place(P.keyText, M.KEY_X, M.KEY_Y)
	P.chevrons = {}
	for i = 1, 2 do
		local c = P.callText:CreateTexture(nil, "OVERLAY")
		c:SetTexture(MEDIA .. "Chevron.png")
		c:SetBlendMode("ADD")
		if P.flip then c:SetTexCoord(1, 0, 0, 1) end
		P.Place(c, M.CHEV_X[i], 0, 6.9, 6.9)
		P.chevrons[i] = c
	end
end

--------------------------------------------------------------------------------
-- The engine's slots: diamonds and the copies' line for every Echo, the swap gates, Holy Shield's charges
--------------------------------------------------------------------------------

local function IdSet(ids)
	local set = {}
	for _, id in ipairs(ids) do set[id] = true end
	return set
end

-- One container on its own holder (ours: hiding the holder hides what the engine shows), one slot in it. init(button)
-- styles the button inside initializeFrame, the only moment it may be styled. Returns the holder, or nil when the client
-- refused (counted for the recorder).
local function Slot(P, name, ids, init, place)
	local record = S.Record()
	local holder = CreateFrame("Frame", nil, P.frame)
	holder:SetAllPoints(P.frame)
	holder:SetFrameLevel(P.frame:GetFrameLevel() + 7)
	local anchor -- the button's place: a frame under the container, set by init's caller
	local ok, err = pcall(function()
		local container = CreateFrame("AuraContainer", nil, holder, "CustomAuraContainerTemplate")
		container:SetSize(1, 1)
		container:SetPoint("CENTER", holder, "CENTER", 0, 0)
		pcall(container.SetEditModePreviewEnabled, container, false)
		container:Hide()
		container:SetEnabled(true)
		anchor = CreateFrame("Frame", nil, container)
		holder.anchor, holder.container = anchor, container
		place(anchor)
		container:AddAuraSlot(name, "HELPFUL", {
			candidateFilters = { includeSpellIDs = IdSet(ids) },
			initializeFrame = Guard(function(button)
				button:ClearAllPoints()
				button:SetAllPoints(anchor)
				-- the engine's button would take the mouse (a tooltip, clicks and camera turns eaten near the screen's
				-- middle): nothing of the display does (PlateAuras.lua P.HandOver)
				pcall(button.EnableMouse, button, false)
				pcall(button.SetMouseMotionEnabled, button, false)
				pcall(button.SetMouseClickEnabled, button, false)
				local good, why = pcall(init, button)
				if record and not good then record.slots[P.key .. "." .. name] = tostring(why):gsub("^.-:%d+: ", ""):sub(1, 60) end
			end),
		})
		container:SetUnit("player")
		container:Show()
	end)
	if record then
		record.slots[P.key .. "." .. name] = ok and (record.slots[P.key .. "." .. name] or "ok") or tostring(err):gsub("^.-:%d+: ", ""):sub(1, 60)
	end
	if not ok then holder:Hide() return nil end
	return holder
end

-- An application bar on the button: the lit diamonds (shown k of n by the engine).
local function PipBar(P, button, color, n)
	local bar = CreateFrame("StatusBar", nil, button)
	bar:SetAllPoints(button)
	bar:SetStatusBarTexture(MEDIA .. "Pips" .. n .. ".png")
	local fill = bar:GetStatusBarTexture()
	if fill then fill:SetBlendMode("ADD") end
	bar:SetStatusBarColor(RGB(color))
	if P.flip then bar:SetReverseFill(true) end
	bar:SetMinMaxValues(0, n)
	bar:SetValue(0)
	button:SetApplicationBar(bar, { maxApplications = n, minApplications = 0, interpolation = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate or nil })
	return bar
end

function D.BuildSlots(P)
	local rect = P.pipRect
	local function PipAnchor(anchor)
		anchor:SetSize(rect.w, rect.h)
		anchor:SetPoint("CENTER", P.frame, "CENTER", P.X(rect.x), rect.y)
	end
	if P.kind == "shield" then
		P.slots = { shield = Slot(P, "shield", M.SHIELD, function(button) PipBar(P, button, M.PALE, 4) end, PipAnchor) }
		P.slotOk = P.slots.shield ~= nil
		return
	end
	P.slots, P.gates = {}, {}
	for _, kind in ipairs(M.ECHO_KINDS) do
		local def = M.KINDS[kind]
		local color = def.color
		local h = Slot(P, "echo" .. kind, { def.echo }, function(button)
			PipBar(P, button, color, 3)
			-- the copies' 15 s line, under the diamonds
			local life = CreateFrame("StatusBar", nil, button)
			life:SetSize(M.LIFE_W, M.LIFE_H)
			local dx = M.LIFE_X - (rect.x - rect.w / 2)
			local dy = (M.LIFE_Y) - (rect.y - rect.h / 2)
			if P.flip then life:SetPoint("TOPRIGHT", button, "BOTTOMRIGHT", -dx, dy) else life:SetPoint("TOPLEFT", button, "BOTTOMLEFT", dx, dy) end
			local back = life:CreateTexture(nil, "BACKGROUND")
			back:SetAllPoints(life)
			back:SetColorTexture(0, 0, 0, 0.75)
			life:SetStatusBarTexture(WHITE)
			life:SetStatusBarColor(RGB(M.Mix(color, WHITE_C, 0.25)))
			if P.flip then life:SetReverseFill(true) end
			button:SetDurationBar(life)
		end, PipAnchor)
		P.slots[kind] = h
		if h then P.slotOk = true end
	end
	-- the gates: the swap call drawn by the engine when the copies cannot be read
	for home, pair in pairs(M.PAIRS) do
		for _, phase in ipairs({ "build", "spend" }) do
			local watch = phase == "build" and home or pair.spend    -- whose copies open the gate
			local target = phase == "build" and pair.spend or home   -- the seal it calls for
			-- (spend: any copy of the spender's own; the engine reads the raw applications, and one copy may read 0)
			local min = phase == "build" and pair.build or 0
			local key = home .. "-" .. phase
			local h = Slot(P, "gate" .. key, { M.KINDS[watch].echo }, function(button)
				local bar = CreateFrame("StatusBar", nil, button)
				bar:SetAllPoints(button)
				bar:SetStatusBarTexture(WHITE)
				local fill = bar:GetStatusBarTexture()
				if fill then fill:SetAlpha(0) end
				D.GateBadge(P, bar, target)
				button:SetApplicationBar(bar, { minApplications = min, maxApplications = min + 1 })
			end, function(anchor)
				anchor:SetSize(M.NS, M.NS)
				anchor:SetPoint("CENTER", P.frame, "CENTER", P.X(M.NX), 0)
			end)
			if h then
				h:Hide()
				P.gates[key] = h
			end
		end
	end
end

-- The engine-drawn call: the seal's icon, edge, glow, name and key, still (no Lua runs under an engine button in combat).
function D.GateBadge(P, bar, kind)
	local def = M.KINDS[kind]
	local glow = bar:CreateTexture(nil, "BACKGROUND")
	glow:SetTexture(MEDIA .. "SoftGlow.png")
	glow:SetBlendMode("ADD")
	glow:SetVertexColor(RGB(def.color))
	glow:SetAlpha(0.55)
	glow:SetPoint("CENTER", bar, "CENTER")
	glow:SetSize(M.NS * 2, M.NS * 2)
	local back = bar:CreateTexture(nil, "BORDER")
	back:SetColorTexture(0.02, 0.016, 0.012, 1)
	back:SetPoint("CENTER", bar, "CENTER")
	back:SetSize(M.NS + 3, M.NS + 3)
	local icon = bar:CreateTexture(nil, "ARTWORK")
	icon:SetTexture(S.IconOf(kind))
	icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	icon:SetAllPoints(bar)
	local top, bottom = M.Mix(def.color, WHITE_C, 0.5), M.Mix(def.color, { 0, 0, 0 }, 0.35)
	local half = M.NS / 2 + 0.5
	for _, spec in ipairs({ { 0, half, M.NS + 2, 0.9, top }, { 0, -half, M.NS + 2, 0.9, bottom }, { -half, 0, 0.9, M.NS + 2, def.color }, { half, 0, 0.9, M.NS + 2, def.color } }) do
		local line = bar:CreateTexture(nil, "OVERLAY")
		line:SetTexture(WHITE)
		line:SetVertexColor(RGB(spec[5]))
		line:SetPoint("CENTER", bar, "CENTER", spec[1], spec[2])
		line:SetSize(spec[3], spec[4])
	end
	local name = bar:CreateFontString(nil, "OVERLAY")
	name:SetFont(ns.Style.GAME_FONT, 11, "OUTLINE")
	name:SetTextColor(1, 0.878, 0.541)
	name:SetPoint("CENTER", bar, "CENTER", P.X(M.NAME_X - M.NX), M.NAME_Y)
	name:SetText(def.name)
	local key = bar:CreateFontString(nil, "OVERLAY")
	key:SetFont(ns.Style.GAME_FONT, 10, "OUTLINE")
	key:SetTextColor(1, 1, 1)
	key:SetPoint("CENTER", bar, "CENTER", P.X(M.KEY_X - M.NX), M.KEY_Y)
	key:SetText(S.KeyOf(kind))
	for i = 1, 2 do
		local c = bar:CreateTexture(nil, "OVERLAY")
		c:SetTexture(MEDIA .. "Chevron.png")
		c:SetBlendMode("ADD")
		c:SetVertexColor(1, 0.91, 0.67)
		if P.flip then c:SetTexCoord(1, 0, 0, 1) end
		c:SetPoint("CENTER", bar, "CENTER", P.X(M.CHEV_X[i] - M.NX), 0)
		c:SetSize(6.9, 6.9)
	end
	P.gateKeys = P.gateKeys or {}
	P.gateKeys[#P.gateKeys + 1] = { text = key, kind = kind }
end

-- A key changed (out of combat only: the gate's texts live under an engine button).
function D.RefreshKeys()
	if InCombatLockdown() then return end
	for _, P in pairs(panels) do
		for _, k in ipairs(P.gateKeys or {}) do
			local ok, err = pcall(k.text.SetText, k.text, S.KeyOf(k.kind))
			-- (the text lives under an engine button: a refusal is written down for the report)
			local record = not ok and S.Record()
			if record then record.slots[P.key .. ".key." .. k.kind] = tostring(err):gsub("^.-:%d+: ", ""):sub(1, 60) end
		end
	end
end

--------------------------------------------------------------------------------
-- Painting one frame
--------------------------------------------------------------------------------

local function Tex(t, x, y, size, col, alpha, P)
	if alpha <= 0.004 or size <= 0.05 then t:Hide() return end
	t:ClearAllPoints()
	t:SetPoint("CENTER", P.frame, "CENTER", P.X(x), y)
	t:SetSize(size, size)
	t:SetVertexColor(col[1] / 255, col[2] / 255, col[3] / 255)
	t:SetAlpha(math.min(1, alpha))
	t:Show()
end

local function SparkSprites(P, i)
	local s = P.sparks[i]
	if not s then
		s = { glow = P.Sprite("SoftGlow", 3), core = P.Sprite("SoftCore", 4), star = P.Sprite("Star", 5) }
		P.sparks[i] = s
	end
	return s
end

local spark = {}
-- The light for a look (M.Look) at a time.
local function PaintArc(P, look, time, still)
	local col, beat = look.color, look.beat
	local r, g, b = col[1] / 255 * beat, col[2] / 255 * beat, col[3] / 255 * beat
	local left = look.left
	local _, yEnd = M.At(left)
	if left >= 0.999 then yEnd = M.TEX_T end
	if left <= 0.001 then yEnd = M.TEX_B end
	P.ClipTo(P.litClip, M.TEX_B, yEnd)
	-- the halo: full up to left - .09, then the bands (a full seal fades at its top too, as the mock-up)
	local function YAt(s) if s >= 0.999 then return M.TEX_T end if s <= 0.001 then return M.TEX_B end return (select(2, M.At(s))) end
	local from = M.TEX_B
	for i, h in ipairs(P.halos) do
		local band = HALO_BANDS[i - 1]
		local to = YAt(left + (band and band[2] or HALO_BANDS[1][1]))
		if left <= 0.001 or to <= from + 0.01 then
			h.clip:Hide()
		else
			P.ClipTo(h.clip, from, to)
			h.tex:SetVertexColor(r * 0.75, g * 0.55, b * 0.5)
			h.tex:SetAlpha(band and band[3] or 1)
			h.clip:Show()
			from = to
		end
	end
	P.rim:SetVertexColor(RGB(col))
	P.rim:SetAlpha(0.1)
	P.body:SetVertexColor(r, g, b)
	P.body:SetAlpha(0.59)
	local hot = M.Mix(col, WHITE_C, 0.8)
	P.core:SetVertexColor(hot[1] / 255 * beat, hot[2] / 255 * beat, hot[3] / 255 * beat)
	P.core:SetAlpha(0.8)
	local phase = (still and 0 or time / FLOW_STEP) % FLOW_FRAMES
	local i = math.floor(phase)
	local frac = phase - i
	for k, tex in ipairs(P.flows) do
		local a = (k - 1 == i and (1 - frac)) or (k - 1 == (i + 1) % FLOW_FRAMES and frac) or 0
		if a > 0.004 then
			tex:SetVertexColor(r, g, b)
			tex:SetAlpha(a)
			tex:Show()
		else
			tex:Hide()
		end
	end
	-- the drained part glows ember in the last seconds
	if look.urge > 0.01 and left < 0.999 then
		P.ClipTo(P.urgeClip, yEnd, M.TEX_T)
		P.urgeBody:SetVertexColor(1, 0.22, 0.06)
		P.urgeBody:SetAlpha(0.34 * look.urge)
		P.urgeHalo:SetVertexColor(1, 0.22, 0.06)
		P.urgeHalo:SetAlpha(0.4 * look.urge)
		P.urgeClip:Show()
	else
		P.urgeClip:Hide()
	end
	-- the tip where the light ends
	local x, y = M.At(left)
	local big = 0.55 + 0.45 * M.Wide(left) / M.TH
	local pulse = still and 1 or (0.8 + 0.2 * math.sin(time * 5.3))
	if left > 0.005 then
		Tex(P.tipGlow, x, y, 22 * big * pulse, col, 0.95, P)
		Tex(P.tipCore, x, y, 22 * big * pulse, M.Mix(col, WHITE_C, 0.75), 0.95, P)
		Tex(P.tipStar, x, y, 25 * big * pulse, M.Mix(col, WHITE_C, 0.5), 0.9, P)
		local _, _, a = M.At(left)
		P.tipStar:SetRotation(P.flip and (math.pi / 2 - a) or (a - math.pi / 2)) -- (the canvas turns the other way)
	else
		P.tipGlow:Hide() P.tipCore:Hide() P.tipStar:Hide()
	end
	-- a fresh seal's band of light running up
	if look.flash and look.flash <= 1.05 then
		local fx, fy = M.At(math.min(1, look.flash))
		Tex(P.flashGlow, fx, fy, 40, col, 0.85, P)
		Tex(P.flashCore, fx, fy, 30, M.Mix(col, WHITE_C, 0.8), 0.9, P)
	else
		P.flashGlow:Hide() P.flashCore:Hide()
	end
	-- sparks
	local n = still and 0 or M.Sparks(left, time, spark)
	local starCol, coreCol = M.Mix(col, WHITE_C, 0.5), M.Mix(col, WHITE_C, 0.75) -- (once a frame, not per spark)
	for i = 1, n do
		local s, t = spark[i], SparkSprites(P, i)
		if s.kind == "star" then
			Tex(t.star, s.x, s.y, s.r * 2, starCol, s.a, P)
			t.star:SetRotation(P.flip and s.turn or -s.turn)
			Tex(t.glow, s.x, s.y, s.r, col, s.a * 0.9, P)
			t.core:Hide()
		else
			Tex(t.glow, s.x, s.y, s.r * 2, col, s.a, P)
			Tex(t.core, s.x, s.y, s.r * 2, coreCol, s.a, P)
			t.star:Hide()
		end
	end
	for i = n + 1, #P.sparks do
		local t = P.sparks[i]
		t.glow:Hide() t.core:Hide() t.star:Hide()
	end
end

-- The column: icon, glow, edge, number; the preview's own diamonds and line.
local function PaintColumn(P, o, look, time)
	local col = look.color
	local breath = 0.5 + 0.5 * math.sin(time * 2.1)
	P.icon:SetTexture(o.icon)
	P.iconGlow:SetVertexColor(RGB(col))
	P.iconGlow:SetAlpha(0.5 + 0.16 * breath)
	PaintEdges(P.edges, col)
	if o.number then
		P.number:SetText(tostring(math.ceil(o.sec - 0.0001)))
		if look.u > 0 then P.number:SetTextColor(1, 0.69, 0.6) else P.number:SetTextColor(1, 0.973, 0.902) end
		P.number:Show()
	else
		P.number:Hide()
	end
	-- the unlit diamonds only where the engine's lit ones can come (a refused slot would read as 0 for good)
	P.pipsDim:SetShown(o.pips ~= false and (o.preview or P.slotOk == true))
	-- the preview draws its own lit diamonds and line (the engine has no aura to show there)
	if o.previewFull and o.previewFull > 0 then
		local rect, k = P.pipRect, o.previewFull / P.pipCount
		local w = rect.w * k
		local x0 = rect.x - rect.w / 2
		P.pipsPreview:ClearAllPoints()
		if P.flip then P.pipsPreview:SetPoint("RIGHT", P.frame, "CENTER", -x0, rect.y) else P.pipsPreview:SetPoint("LEFT", P.frame, "CENTER", x0, rect.y) end
		P.pipsPreview:SetSize(w, rect.h)
		if P.flip then P.pipsPreview:SetTexCoord(k, 0, 0, 1) else P.pipsPreview:SetTexCoord(0, k, 0, 1) end
		P.pipsPreview:SetVertexColor(RGB(o.kept or col))
		P.pipsPreview:Show()
	else
		P.pipsPreview:Hide()
	end
	if o.previewLife and o.previewLife > 0 then
		local w = (M.LIFE_W - 0.8) * o.previewLife
		P.lifeBack:Show()
		P.lifePreview:ClearAllPoints()
		local x0 = M.LIFE_X + 0.4
		if P.flip then P.lifePreview:SetPoint("TOPRIGHT", P.frame, "CENTER", -x0, M.LIFE_Y - 0.4) else P.lifePreview:SetPoint("TOPLEFT", P.frame, "CENTER", x0, M.LIFE_Y - 0.4) end
		P.lifePreview:SetSize(math.max(0.2, w), 1.4)
		P.lifePreview:SetVertexColor(RGB(M.Mix(o.kept or col, WHITE_C, 0.25)))
		P.lifePreview:Show()
	else
		P.lifeBack:Hide()
		P.lifePreview:Hide()
	end
end

-- The swing line: f (0-1) of the swing gone, or nil (no swing known); c its colour.
local function PaintSwing(P, f, c, strong, time, still)
	if not P.swingTrack then return end
	P.swingTrack:SetVertexColor(1, 1, 1)
	P.swingTrack:SetAlpha(0.12)
	if not f then
		P.swingClip:Hide() P.swingDot:Hide() P.swingDotCore:Hide() P.hitGlow:Hide() P.hitStar:Hide()
		return
	end
	local e = 0.04 + 0.92 * f
	local _, ye = M.Out(math.max(0.05, e))
	P.ClipTo(P.swingClip, M.TEX_B, ye)
	P.swingFill:SetVertexColor(RGB(c))
	P.swingFill:SetAlpha(strong and 0.85 or 0.5)
	P.swingClip:Show()
	local x, y = M.Out(e)
	local late = strong and f > 0.8 and not still
	local size = 9 + (late and 4 * math.abs(math.sin(time * 14)) or 0)
	Tex(P.swingDot, x, y, size, c, 1, P)
	Tex(P.swingDotCore, x, y, size, M.Mix(c, WHITE_C, 0.75), 1, P)
	local hit = f < 0.07 and (1 - f / 0.07) or 0
	if hit > 0 then
		local hx, hy = M.Out(0.96)
		Tex(P.hitGlow, hx, hy, 24 * hit, { 255, 240, 200 }, hit, P)
		Tex(P.hitStar, hx, hy, 26 * hit, { 255, 240, 200 }, hit, P)
		P.hitStar:SetRotation(0.5)
	else
		P.hitGlow:Hide() P.hitStar:Hide()
	end
end

-- The next button: n = { k, age, key, out } or nil.
local function PaintNext(P, n, time, still)
	local nx = P.next
	if not nx then return end
	if not n then nx:Hide() P.callText:Hide() return end
	local def = M.KINDS[n.k]
	local col = def.color
	local age = n.age
	local reduced = still or ns.Motion.reduced
	local pop = 1
	if not reduced then
		if age < 0.28 then pop = 0.5 + 0.62 * math.sin(math.min(1, age / 0.28) * math.pi * 0.62) / math.sin(math.pi * 0.62)
		else pop = 1 + 0.035 * math.sin(time * 7) end
	end
	local a = math.min(1, age / 0.15) * (n.out and (1 - n.out) or 1)
	if reduced then a = n.out and (1 - n.out) or 1 end
	nx:SetScale(pop)
	nx:ClearAllPoints()
	nx:SetPoint("CENTER", P.frame, "CENTER", P.X(M.NX) / pop, 0)
	nx:SetAlpha(a)
	nx.icon:SetTexture(n.icon)
	nx.glow:SetVertexColor(RGB(col))
	nx.glow:SetAlpha(0.42 + 0.16 * (0.5 + 0.5 * math.sin(time * 4.2)))
	PaintEdges(nx.edges, col)
	-- rays: two wheels of nine, turning apart
	local light = M.Mix(col, WHITE_C, 0.35)
	for k = 0, 1 do
		local turn = reduced and k or (time * (k == 1 and -0.5 or 0.75) + k)
		for i = 1, 9 do
			local ray = P.rays[k * 9 + i]
			local phi = -(turn + i * 2 * math.pi / 9) -- the canvas angle, y up
			local len = 24 + 3 * math.sin(time * 5 + i * 2.1 + k)
			local mid = (6 + len) / 2
			ray:ClearAllPoints()
			ray:SetPoint("CENTER", nx, "CENTER", P.X(math.cos(phi) * mid), math.sin(phi) * mid)
			ray:SetSize(len - 6, 4.4)
			ray:SetRotation(P.flip and (math.pi - phi) or phi)
			ray:SetVertexColor(RGB(light))
			ray:SetAlpha(0.42 * 2)
			ray:Show()
		end
	end
	-- the marching edge: four dashes 9 long going round the square
	local side = M.NS + 3
	local perim = side * 4
	local t = reduced and 0 or (time * 1.1 % 1)
	local edge = M.Mix(col, WHITE_C, 0.7)
	for i = 0, 3 do
		local start = (i * perim / 4 + t * perim / 4) % perim
		D.Dash(nx, P.dashes[i * 2 + 1], P.dashes[i * 2 + 2], start, 9, side, edge, P)
	end
	-- the ring when it comes
	if age < 0.5 and not reduced then
		local rad = 14 + age * 24
		nx.At(nx.ring, 0, 0, rad * 2, rad * 2)
		nx.ring:SetVertexColor(RGB(col))
		nx.ring:SetAlpha(0.8 * (1 - age / 0.5))
		nx.ring:Show()
	else
		nx.ring:Hide()
	end
	nx:Show()
	-- name, key, chevrons
	P.callText:SetAlpha(a)
	P.name:SetText(def.name)
	P.keyText:SetText(n.key or "")
	for i, c in ipairs(P.chevrons) do
		local blink = reduced and 1 or (0.3 + 0.7 * math.max(0, math.sin(time * 7 - (i - 1) * 1.3)))
		c:SetVertexColor(1, 0.91, 0.67)
		c:SetAlpha(blink)
	end
	P.callText:Show()
end

-- One dash of the edge, from a point along the square's edge (0 = top left, clockwise), split at a corner.
function D.Dash(nx, a, b, start, len, side, col, P)
	local half = side / 2
	local function Part(t, from, size)
		local edgeIndex = math.floor(from / side) % 4
		local along = from - math.floor(from / side) * side
		local x, y, w, h
		if edgeIndex == 0 then x, y, w, h = -half + along + size / 2, half, size, 1.8
		elseif edgeIndex == 1 then x, y, w, h = half, half - along - size / 2, 1.8, size
		elseif edgeIndex == 2 then x, y, w, h = half - along - size / 2, -half, size, 1.8
		else x, y, w, h = -half, -half + along + size / 2, 1.8, size end
		t:ClearAllPoints()
		t:SetPoint("CENTER", nx, "CENTER", P.X(x), y)
		t:SetSize(w, h)
		t:SetVertexColor(RGB(col))
		t:SetAlpha(0.95)
		t:Show()
	end
	local room = side - (start % side)
	if room >= len then
		Part(a, start, len)
		b:Hide()
	else
		Part(a, start, room)
		Part(b, (start + room) % (side * 4), len - room)
	end
end

--------------------------------------------------------------------------------
-- What to show: the real state, or the preview
--------------------------------------------------------------------------------

local function Want(time)
	local out = {}
	local side = db and db.side or "left"
	local function Sides(make)
		if side ~= "right" then out.sealL = make(false) end
		if side ~= "left" then out.sealR = make(true) end
	end
	local showNumber = not db or db.number ~= false
	local showNext = not db or db.nextButton ~= false
	if preview then
		local e = preview.still and preview.e or (time - preview.t0)
		local f
		if preview.mode == "fight" then f = M.Fight(e, preview.home or "c") else f = M.STILLS[preview.mode](e) end
		local homeColor = M.KINDS[f.home or "c"].color
		local nx = f.next and showNext and { k = f.next.k, age = f.next.age, key = f.next.key, icon = S.IconOf(f.next.k) } or nil
		Sides(function()
			return { sec = f.sec, dur = M.SEAL_TIME, color = M.KINDS[f.k].color, icon = S.IconOf(f.k), number = showNumber,
				previewFull = f.full, previewLife = f.life, kept = homeColor, swing = f.swing, swingStrong = f.next ~= nil and showNext,
				swingColor = nx and M.KINDS[nx.k].color or { 236, 226, 200 }, next = nx, born = f.born and (time - f.born) or nil,
				pips = not f.nopips, preview = true }
		end)
		if f.shield then
			local other = side == "right" and "shieldL" or "shieldR"
			if side ~= "both" then
				-- (Holy Shield shows no seconds: the mock-up's holy())
				out[other] = { sec = f.shield.sec, dur = M.SHIELD_TIME, color = M.PALE, icon = S.IconOf("hs"), number = false, calm = true, previewFull = f.shield.full, preview = true }
			end
		end
		return out
	end
	local now = S.clock()
	local seal = S.Seal()
	local inCombat = InCombatLockdown()
	local visible = seal and (seal.start + seal.dur > now) and (not db.combatOnly or inCombat)
	if visible then
		local swing = S.Swing()
		local f
		if swing and swing.dur > 0 and inCombat then
			local since = now - swing.start
			if since >= 0 and since <= swing.dur * 1.5 then f = math.min(1, since / swing.dur) end
		end
		local nx
		if showNext and call then
			if not current or current.k ~= call then current = { k = call, since = now } end
			nx = { k = call, age = now - current.since, key = S.KeyOf(call), icon = S.IconOf(call) }
		else
			current = nil
		end
		local sealIcon = S.IconOf(seal.kind)
		Sides(function()
			return { sec = seal.start + seal.dur - now, dur = seal.dur, color = M.KINDS[seal.kind].color, icon = sealIcon, number = showNumber,
				swing = f, swingStrong = nx ~= nil, swingColor = nx and M.KINDS[nx.k].color or { 236, 226, 200 }, next = nx,
				born = seal.born, pips = S.Talent() }
		end)
	end
	local shield = S.Shield()
	if db.holyShield and shield and shield.start + shield.dur > now and side ~= "both" and (not db.combatOnly or inCombat) then
		local other = side == "right" and "shieldL" or "shieldR"
		out[other] = { sec = shield.start + shield.dur - now, dur = shield.dur, color = M.PALE, icon = S.IconOf("hs"), number = false, calm = true, born = shield.born }
	end
	return out
end

local function GateShown(P, which)
	if not P.gates then return end
	for key, h in pairs(P.gates) do h:SetShown(key == which) end
end

local last = 0
-- Returns whether anything is wanted or still fading.
local function Paint(time)
	-- a frozen preview (the shots) is drawn at its own moment, sparks and all, exactly as the mock-up draws it then
	local frozen = preview and preview.still
	if frozen then time = preview.e end
	-- reduced motion, or the page's Moving light off: no flow, no sparks, no pulse (the arc still drains)
	local still = ns.Motion.reduced or (db and db.motion == false)
	local want = Want(time)
	for key, P in pairs(panels) do
		local o = want[key]
		local target = o and 1 or 0
		-- fades: in .15 s, out .3 s
		if P.alpha ~= target then
			local step = (target > P.alpha) and (FRAME_RATE / 0.15) or (FRAME_RATE / 0.3)
			if still or frozen then step = 1 end
			P.alpha = target > P.alpha and math.min(target, P.alpha + step) or math.max(target, P.alpha - step)
		end
		if o then P.last = o end
		local show = P.alpha > 0.001
		P.frame:SetShown(show)
		P.frame:SetAlpha(P.alpha)
		if show and P.last then
			o = P.last
			-- (born: when the seal came, a GetTime stamp; the real one on the cast clock)
			local look = M.Look(o.sec, o.dur, o.color, time, nil, o.calm)
			local age = o.born and ((preview and time or S.clock()) - o.born) or 9
			look.flash = age < 0.75 and (age / 0.75 * 1.1) or nil
			PaintArc(P, look, time, still)
			PaintColumn(P, o, look, time)
			if P.kind == "seal" then
				PaintSwing(P, o.swing, o.swingColor or { 236, 226, 200 }, o.swingStrong, time, still)
				PaintNext(P, o.next, time, still)
				GateShown(P, (not preview and not o.next and db and db.nextButton ~= false) and gate or nil)
				-- one strip of diamonds on the rectangle: the copies that matter now (none in the preview: it draws its own)
				local pipKind = not preview and S.PipKind() or nil
				for kind, h in pairs(P.slots or {}) do h:SetShown(kind == pipKind) end
			end
		end
	end
	if preview then return true end
	if next(want) then return true end
	for _, P in pairs(panels) do if P.alpha > 0 then return true end end
	return false
end
D.Paint = Paint

local function OnUpdate(_, elapsed)
	last = last + elapsed
	-- still (reduced motion, Moving light off): ten frames a second are enough for the drain and the number
	if last < ((ns.Motion.reduced or (db and db.motion == false)) and 0.1 or FRAME_RATE) then return end
	last = 0
	local time = GetTime()
	if not preview and time >= nextDecide then
		nextDecide = time + DECIDE_EVERY
		call, gate = S.Decide()
	end
	-- asleep when nothing is wanted and nothing is fading (a cast, combat or a setting wakes it: D.Wake)
	if not Paint(time) then root:SetScript("OnUpdate", nil) root.awake = false end
end

-- Something changed (a cast, combat, a setting): wake the painter.
function D.Wake()
	if not root then return end
	if not root.awake then
		root.awake = true
		last = FRAME_RATE
		root:SetScript("OnUpdate", Guard(OnUpdate))
	end
end

--------------------------------------------------------------------------------
-- Building, placing, settings
--------------------------------------------------------------------------------

function D.Build(settings)
	db = settings or db
	if built then return end
	built = true
	root = CreateFrame("Frame", "SpookieUIPaladinSeal", UIParent)
	root:SetSize(360, 280)
	root:SetFrameStrata("LOW")
	root:EnableMouse(false)
	if root.SetMouseClickEnabled then root:SetMouseClickEnabled(false) end
	panels.sealL = NewPanel("sealL", false, "seal")
	panels.sealR = NewPanel("sealR", true, "seal")
	panels.shieldL = NewPanel("shieldL", false, "shield")
	panels.shieldR = NewPanel("shieldR", true, "shield")
	for _, key in ipairs({ "sealL", "sealR", "shieldL", "shieldR" }) do D.BuildSlots(panels[key]) end
	D.Place()
end

function D.Place()
	if not root then return end
	local point = db and db.point
	local x, y = 0, 6
	if type(point) == "table" and type(point[1]) == "number" and type(point[2]) == "number" then x, y = point[1], point[2] end
	-- the size scales round the saved place (kept in UIParent's units)
	local scale = math.max(0.5, math.min(2, ((db and tonumber(db.size)) or 100) / 100))
	root:SetScale(scale)
	root:ClearAllPoints()
	root:SetPoint("CENTER", UIParent, "CENTER", x / scale, y / scale)
end

function D.Refresh(settings, enabled)
	db = settings or db
	if not root then return end
	D.Place()
	if not enabled then
		preview = nil
		for _, P in pairs(panels) do P.alpha = 0 P.frame:Hide() if P.gates then GateShown(P, nil) end end
		root:Hide()
		root:SetScript("OnUpdate", nil)
		root.awake = false
		return
	end
	root:Show()
	D.Wake()
end

-- The preview (Test mode, the move mode, /spookie paladinseal, uisim): "fight" plays the mock-up's fight, a still's key
-- (M.STILLS) one of its moments; still = true freezes the motion (the shots); nil ends it.
function D.Preview(mode, still, home)
	if not root then return end
	if not mode or mode == "off" then
		preview = nil
	else
		if mode ~= "fight" and not M.STILLS[mode] then mode = "fight" end
		-- frozen at the mock-up's own moment: 8.6 s into the fight (its reduced-motion frame), 3 s for a still
		preview = { mode = mode, t0 = GetTime(), e = mode == "fight" and 8.6 or 3, still = still and true or false, home = home }
		root:Show()
	end
	D.Wake()
	Paint(GetTime())
end
function D.Previewing() return preview ~= nil end
function D.Root() return root end
function D.Panels() return panels end
function D.Built() return built end
function D.CurrentCall() return call, gate end
function D.SetCall(c, g) call, gate = c, g end -- (the harness)
