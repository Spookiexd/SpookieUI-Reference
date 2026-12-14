-- Glows and icon motion for icons of ours (nameplate crowd control, big buffs, totems, friendly icons, previews):
--   Soft     a blurred bloom round the icon in its colour, brightest at the edge and fading out, with a light rim
--            just inside the edge (the user's Spirit Link Totem example, 2026-10-11).
--   Pulse    the same bloom breathing in alpha.
--   Radiant  the bloom with small sparkles running round the edge.
--   Sparkle  the sparkles alone.
--   Proc     Blizzard's action-button proc ring (its loop flipbook atlas), greyed and tinted in the colour.
--   Pixel    thin lines marching round the edge, whole physical pixels thick.
-- Icon motion: Breathe (grows to 1.08 and back over 1.6 s), Pulse (alpha 1 -> 0.7), Bounce (a small bob), Pop (one
-- quick scale-in when the icon appears).
-- Never a gold frame: every glow is the colour the caller passes (the user, 2026-10-11: "...").
--
-- Our own implementation: no other addon's code (LibCustomGlow's ideas - a nine-slice bloom, dots on the edge, lines
-- marching round it - are common knowledge; none of its code or textures is used). Textures: Media/Glow/Soft.png and
-- Spark.png (made by docs/make-glow-art.js) and the proc ring atlas UI-HUD-ActionBar-Proc-Loop-Flipbook, which
-- Blizzard's own Forever action bars use (Blizzard_ActionBar/Shared/ActionButtonSpellAlerts.xml: 6 x 5 frames, 1 s,
-- 1.4 x the button); checked with C_Texture.GetAtlasInfo before use, a soft bloom when it is missing.
--
-- Everything that moves is an AnimationGroup the engine runs: no OnUpdate, no ticker. Loops run only while their
-- frame shows: a frame of ours starts them in its OnShow and stops them in its OnHide. An engine aura button
-- (Blizzard_AuraContainer, opts.engine) is closed to addon code while auras are secret, so there the groups are handed
-- to button:AddAuraShownAnimation (Blizzard_CustomAuraButton.lua): the engine plays them when its aura shows, in
-- combat too, and stops them when it goes. Reduce motion (General page): nothing moves - the glow is the still bloom
-- (Pulse and Proc draw the plain bloom; sparkles and pixel lines stand still) and the icon stands still.
-- Holders are pooled: a frame of ours that drops its glow hands the holder back for the next one. A frame inside an
-- engine aura button (opts.engine or opts.fixed, or Glow.Prepare) gets its own holder, created as its child and kept
-- for good: the button carries forbidden aspects (Blizzard_AuraButton.xml) and the game refuses to move an existing
-- frame into it - "Frame:SetParent(): Reparenting disallowed as child object would inherit forbidden aspects" (0.87.41
-- in game; rulebook "Never SetParent into an engine aura button"). A child created there at once is allowed (as
-- Modules/UnitFrames/Auras.lua builds its holders). Every SetParent here is guarded: a refused one gets such a holder.

local _, ns = ...

local Glow = {}
ns.Glow = Glow

local issecret = issecretvalue or function() return false end

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\Glow\\"
local SOFT = MEDIA .. "Soft.png"
local SOFT_SLICE = MEDIA .. "SoftSlice.png" -- 64 x 64, its margins 31 (docs/make-glow-art.js bloomSlice)
local SLICE_MARGIN = 31
local SPARK = MEDIA .. "Spark.png"
local PROC_ATLAS = "UI-HUD-ActionBar-Proc-Loop-Flipbook"

--------------------------------------------------------------------------------
-- Choices and colours the pages use
--------------------------------------------------------------------------------

Glow.STYLE_CHOICES = {
	{ value = "none", label = "None" },
	{ value = "soft", label = "Soft" },
	{ value = "pulse", label = "Pulse" },
	{ value = "radiant", label = "Radiant" },
	{ value = "sparkle", label = "Sparkle" },
	{ value = "proc", label = "Proc" },
	{ value = "pixel", label = "Pixel" },
}
Glow.ANIM_CHOICES = {
	{ value = "none", label = "None" },
	{ value = "breathe", label = "Breathe" },
	{ value = "pulse", label = "Pulse" },
	{ value = "bounce", label = "Bounce" },
	{ value = "pop", label = "Pop" },
}
Glow.STYLE_TIP = "Soft: a blurred glow round the icon. Pulse: the glow breathes. Radiant: the glow with sparkles running round the edge. Sparkle: the sparkles only. Proc: the action bar's proc ring. Pixel: thin lines running round the edge. Reduce motion keeps every glow still."
Glow.ANIM_TIP = "Breathe: the icon slowly grows and shrinks. Pulse: it fades a little and back. Bounce: a small bob. Pop: one quick grow-in when it appears. Off with Reduce motion."
Glow.AUTO_TIP = "Auto: the icon's own color where there is one (a totem's element), else the kind's color. Off: the color you pick."

local STYLES = {}
for _, choice in ipairs(Glow.STYLE_CHOICES) do STYLES[choice.value] = true end
local ANIMS = {}
for _, choice in ipairs(Glow.ANIM_CHOICES) do ANIMS[choice.value] = true end

-- "Auto" colours: a totem's element, and a colour per kind of icon. No gold anywhere.
Glow.COLORS = {
	earth = { 0.6, 0.86, 0.32 }, fire = { 1, 0.42, 0.12 }, water = { 0.22, 0.62, 1 }, air = { 0.78, 0.92, 1 },
	other = { 0.3, 1, 0.85 },
	crowdControl = { 0.4, 0.78, 1 }, dispel = { 0.72, 0.45, 1 },
	defensive = { 1, 0.4, 0.8 }, external = { 0.4, 1, 0.6 }, important = { 1, 0.45, 0.28 }, cooldown = { 0.35, 1, 0.75 },
}
Glow.ELEMENT_COLORS = { EARTH = Glow.COLORS.earth, FIRE = Glow.COLORS.fire, WATER = Glow.COLORS.water, AIR = Glow.COLORS.air,
	OTHER = Glow.COLORS.other }

-- The colour to draw with: the auto colour while auto is on (or nothing else is given), else the picked one.
function Glow.Color(auto, custom, autoColor)
	if auto and type(autoColor) == "table" then return autoColor end
	if type(custom) == "table" then return custom end
	return autoColor or { 1, 1, 1 }
end

-- UI units per physical pixel for a region: SpookieUI's one pixel helper (UI/Pixel.lua, 0.99.116; this was a copy).
function Glow.PixelSize(region)
	return ns.Pixel.Size(region)
end

local function Reduced() return ns.Motion and ns.Motion.reduced and true or false end

local atlasKnown = {}
function Glow.HasAtlas(name)
	local known = atlasKnown[name]
	if known ~= nil then return known end
	known = false
	if C_Texture and C_Texture.GetAtlasInfo then
		local ok, info = pcall(C_Texture.GetAtlasInfo, name)
		known = ok and type(info) == "table" or false
	end
	atlasKnown[name] = known
	return known
end

--------------------------------------------------------------------------------
-- Groups: what is playing (the harness reads it), handed to an engine button or not
--------------------------------------------------------------------------------

local playing = setmetatable({}, { __mode = "k" })

local function Play(group)
	if group and pcall(group.Play, group) then playing[group] = true end
end

local function Stop(group)
	if not group then return end
	pcall(group.Stop, group)
	playing[group] = nil
end

-- Inside an engine aura button IsVisible answers a secret boolean while auras are secret (0.87.42 in game: "attempt to
-- compare local 'visible' (a secret boolean value)"): a secret answer reads as "not known to be shown", so nothing is
-- started from here - the engine plays the groups handed to it when its aura shows.
local function Visible(frame)
	local ok, visible = pcall(frame.IsVisible, frame)
	if not ok or issecret(visible) then return false end
	return visible == true
end

-- An owner (a glow holder or a motion record) runs `list` from now on: groups it no longer wants stop and leave the
-- engine's list; new ones are handed to the engine (when there is one). PlayNow starts them when the frame shows.
-- No table per call on this path (the plate burst audit, 2026-10-12: a city's icon sets ran it thousands of times in
-- one frame): one scratch set, an empty list that is never written, and each owner's two lists taken in turn.
local want = {} -- SetWanted's scratch set, emptied after each call
local NONE = {} -- "nothing wanted": never written into
local function NextList(owner)
	local list = owner.listA
	if not list then list = {} owner.listA = list end
	if list == owner.wanted then
		list = owner.listB
		if not list then list = {} owner.listB = list end
	end
	wipe(list)
	return list
end

local function SetWanted(owner, list, engine, restart)
	for _, group in ipairs(list) do want[group] = true end
	for _, group in ipairs(owner.wanted or NONE) do
		if not want[group] or restart then
			if not want[group] and owner.handed[group] and owner.engine then
				pcall(owner.engine.RemoveAuraShownAnimation, owner.engine, group)
				owner.handed[group] = nil
			end
			Stop(group)
		end
	end
	wipe(want)
	owner.wanted = list
	if engine then owner.engine = engine end
	for _, group in ipairs(list) do
		if engine and not owner.handed[group] then
			if type(engine.AddAuraShownAnimation) == "function" and pcall(engine.AddAuraShownAnimation, engine, group) then
				owner.handed[group] = true
				owner.pinned = true
			end
		end
	end
end

-- Out of combat (a restyle, a frame of ours): what the owner wants runs now if the frame shows - the engine's too,
-- which would otherwise wait for its aura to show again.
local function PlayNow(owner, frame)
	if not Visible(frame) then return end
	for _, group in ipairs(owner.wanted) do
		if not playing[group] then Play(group) end
	end
end

-- A frame of ours shows or hides: its loops start or stop (the engine does that for the groups it holds).
local function RunShown(owner)
	for _, group in ipairs(owner.wanted or {}) do
		if not owner.handed[group] then Play(group) end -- a one-off (Pop) plays again on every show
	end
end

local function RunHidden(owner)
	for _, group in ipairs(owner.wanted or {}) do
		if not owner.handed[group] then Stop(group) end
	end
end

--------------------------------------------------------------------------------
-- The holder and its parts (built the first time a style needs them)
--------------------------------------------------------------------------------

local stash = CreateFrame("Frame")
stash:Hide()
local pool = {}
local holders = setmetatable({}, { __mode = "k" }) -- frame -> holder
local applied = setmetatable({}, { __mode = "k" }) -- frame -> the opts its glow was last applied with

-- parent: the stash for a pooled holder; the frame itself for a fixed one (created there, never moved: pinned).
local function NewHolder(parent)
	local h = CreateFrame("Frame", nil, parent or stash)
	h.wanted, h.handed = {}, {}
	h:SetScript("OnShow", RunShown)
	h:SetScript("OnHide", RunHidden)
	if parent then
		h.pinned = true
		h:Hide()
		h:SetAllPoints(parent)
	end
	return h
end

-- The holder for frame, made the first time: a fixed one (its own child) or one from the pool moved onto it. A move
-- the game refuses (a frame inside an engine aura button nobody flagged) leaves the pooled holder in the pool and
-- builds a fixed one instead.
local function HolderFor(frame, fixed)
	local h = holders[frame]
	if h then return h end
	if fixed then
		h = NewHolder(frame)
	else
		h = table.remove(pool) or NewHolder()
		if pcall(h.SetParent, h, frame) then
			h:ClearAllPoints()
			h:SetAllPoints(frame)
		else
			pool[#pool + 1] = h
			h = NewHolder(frame)
		end
	end
	holders[frame] = h
	return h
end

-- A frame inside an engine aura button: its holder is made now, as its child, while the engine runs initializeFrame
-- (the button is open to us then), so a glow chosen later never has to create or move anything into the button.
function Glow.Prepare(frame)
	if frame then HolderFor(frame, true) end
end

-- The bloom: Soft.png round the frame, so the falloff starts at the edge whatever the size - one sliced texture since
-- 0.97.3 (BuildSlice below); these eight pieces (corners from its quarters, sides from its middle row and column) only
-- on a client without the slice call - and a light rim just inside the edge (gradients). Its pulse is an alpha loop on
-- the bloom's own frame.
local NO_PIECES = {} -- the sliced bloom's pieces: none (never written)
local BLOOM = {
	-- point, the frame's point, outward x, outward y, texcoords; sides span between two corners
	{ "BOTTOMRIGHT", "TOPLEFT", -1, 1, 0, 0.5, 0, 0.5 },
	{ side = "top", 0.49, 0.51, 0, 0.5 },
	{ "BOTTOMLEFT", "TOPRIGHT", 1, 1, 0.5, 1, 0, 0.5 },
	{ side = "right", 0.5, 1, 0.49, 0.51 },
	{ "TOPLEFT", "BOTTOMRIGHT", 1, -1, 0.5, 1, 0.5, 1 },
	{ side = "bottom", 0.49, 0.51, 0.5, 1 },
	{ "TOPRIGHT", "BOTTOMLEFT", -1, -1, 0, 0.5, 0.5, 1 },
	{ side = "left", 0, 0.5, 0.49, 0.51 },
}

-- Off the pixel grid, as Blizzard's own nine-slices (Blizzard_SharedXML/NineSlice.lua DisableSharpening): snapped,
-- each piece rounds to whole pixels on its own, so under Breathe's scale or a plate between pixels two ADD pieces
-- share a pixel and their seam doubles - a bright cross out of every corner (the user's screenshot 2026-10-21).
local function Unsnapped(texture)
	pcall(texture.SetTexelSnappingBias, texture, 0)
	pcall(texture.SetSnapToPixelGrid, texture, false)
end

-- 0.97.3: the bloom is ONE texture the engine slices (Texture:SetTextureSliceMargins: "preferred over legacy nineslice
-- approach that uses 9 separate textures", SimpleTextureBaseAPIDocumentation.lua). The eight ADD pieces below lit a
-- bright cross out of every corner along their seams with Pulse and Breathe, unsnapped or not (0.97.0's try; the
-- user's screenshots 2026-10-21 03:11). Its margins are texels drawn at one unit each, so the texture sits on a frame
-- of its own scaled to the reach (reach / SLICE_MARGIN); the centre (empty) spans the icon. The pieces stay only for
-- a client without the call.
local function BuildSlice(bloom)
	local holder = CreateFrame("Frame", nil, bloom)
	local texture = holder:CreateTexture(nil, "BACKGROUND")
	texture:SetAllPoints()
	if not (texture.SetTextureSliceMargins and texture:SetTexture(SOFT_SLICE) ~= false
		and pcall(texture.SetTextureSliceMargins, texture, SLICE_MARGIN, SLICE_MARGIN, SLICE_MARGIN, SLICE_MARGIN)) then
		holder:Hide()
		return nil
	end
	local stretched = Enum and Enum.UITextureSliceMode and Enum.UITextureSliceMode.Stretched
	if stretched ~= nil and texture.SetTextureSliceMode then pcall(texture.SetTextureSliceMode, texture, stretched) end
	texture:SetBlendMode("ADD")
	Unsnapped(texture)
	holder.texture = texture
	return holder
end

local function BuildBloom(h)
	local bloom = CreateFrame("Frame", nil, h)
	bloom:SetAllPoints(h)
	bloom.pieces, bloom.rim = {}, {}
	bloom.slice = BuildSlice(bloom)
	for index, spec in ipairs(bloom.slice and NO_PIECES or BLOOM) do
		local piece = bloom:CreateTexture(nil, "BACKGROUND")
		piece:SetTexture(SOFT)
		piece:SetBlendMode("ADD")
		Unsnapped(piece)
		if spec.side then piece:SetTexCoord(spec[1], spec[2], spec[3], spec[4])
		else piece:SetTexCoord(spec[5], spec[6], spec[7], spec[8]) end
		bloom.pieces[index] = piece
	end
	for index = 1, 4 do
		local rim = bloom:CreateTexture(nil, "ARTWORK")
		rim:SetColorTexture(1, 1, 1, 1)
		rim:SetBlendMode("ADD")
		Unsnapped(rim)
		bloom.rim[index] = rim
	end
	local pulse = bloom:CreateAnimationGroup()
	pulse:SetLooping("BOUNCE")
	local fade = pulse:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0.3)
	fade:SetDuration(0.9)
	pcall(fade.SetSmoothing, fade, "IN_OUT")
	bloom.pulse = pulse
	h.bloom = bloom
	return bloom
end

-- One colour object per (r, g, b, a), kept: SetGradient copies the values, and the rim asked for eight new ones on
-- every layout (CreateColor builds a table with ColorMixin's methods copied in). A handful of colours and strengths in
-- use; the cache starts over past COLOR_CACHE_MAX.
local colorCache, colorCount = {}, 0
local COLOR_CACHE_MAX = 512
local function CachedColor(r, g, b, a)
	local byG = colorCache[r]
	if not byG then byG = {} colorCache[r] = byG end
	local byB = byG[g]
	if not byB then byB = {} byG[g] = byB end
	local byA = byB[b]
	if not byA then byA = {} byB[b] = byA end
	local color = byA[a]
	if not color then
		if colorCount >= COLOR_CACHE_MAX then
			colorCache, colorCount = {}, 0
			return CachedColor(r, g, b, a)
		end
		color = CreateColor(r, g, b, a)
		byA[a] = color
		colorCount = colorCount + 1
	end
	return color
end

local function Gradient(texture, orientation, r, g, b, fromAlpha, toAlpha)
	if CreateColor and texture.SetGradient then
		local ok = pcall(texture.SetGradient, texture, orientation, CachedColor(r, g, b, fromAlpha), CachedColor(r, g, b, toAlpha))
		if ok then return end
	end
	texture:SetVertexColor(r, g, b, (fromAlpha + toAlpha) / 2)
end

local function LayoutBloom(h, side, reach, gap, color, strength, px)
	local bloom = h.bloom or BuildBloom(h)
	local r, g, b = color[1] or 1, color[2] or 1, color[3] or 1
	local slice = bloom.slice
	if slice then
		-- the frame's units: SLICE_MARGIN of them are the reach; the centre is the icon and the gap round it
		local s = math.max(0.01, reach / SLICE_MARGIN)
		-- every glowed frame is a square icon of `side` (opts.iconSize, else its width): the centre spans it and the gap
		local centre = (side + 2 * gap) / s
		slice:SetScale(s)
		slice:ClearAllPoints()
		slice:SetPoint("CENTER", h, "CENTER", 0, 0)
		slice:SetSize(centre + 2 * SLICE_MARGIN, centre + 2 * SLICE_MARGIN)
		slice.texture:SetVertexColor(r, g, b, strength)
		slice:Show()
	end
	for index, spec in ipairs(slice and NO_PIECES or BLOOM) do
		local piece = bloom.pieces[index]
		piece:ClearAllPoints()
		if spec.side == "top" then
			piece:SetPoint("BOTTOMLEFT", h, "TOPLEFT", -gap, gap)
			piece:SetPoint("BOTTOMRIGHT", h, "TOPRIGHT", gap, gap)
			piece:SetHeight(reach)
		elseif spec.side == "bottom" then
			piece:SetPoint("TOPLEFT", h, "BOTTOMLEFT", -gap, -gap)
			piece:SetPoint("TOPRIGHT", h, "BOTTOMRIGHT", gap, -gap)
			piece:SetHeight(reach)
		elseif spec.side == "left" then
			piece:SetPoint("TOPRIGHT", h, "TOPLEFT", -gap, gap)
			piece:SetPoint("BOTTOMRIGHT", h, "BOTTOMLEFT", -gap, -gap)
			piece:SetWidth(reach)
		elseif spec.side == "right" then
			piece:SetPoint("TOPLEFT", h, "TOPRIGHT", gap, gap)
			piece:SetPoint("BOTTOMLEFT", h, "BOTTOMRIGHT", gap, -gap)
			piece:SetWidth(reach)
		else
			piece:SetPoint(spec[1], h, spec[2], spec[3] * gap, spec[4] * gap)
			piece:SetSize(reach, reach)
		end
		piece:SetVertexColor(r, g, b, strength)
	end
	-- the rim: a few pixels of light inside the edge, brightest at the edge
	local width = math.max(2 * px, math.floor(side * 0.12 / px + 0.5) * px)
	local rimAlpha = strength * 0.55
	local top, right, bottom, left = bloom.rim[1], bloom.rim[2], bloom.rim[3], bloom.rim[4]
	for _, rim in ipairs(bloom.rim) do rim:ClearAllPoints() end
	top:SetPoint("TOPLEFT", h, "TOPLEFT")
	top:SetPoint("TOPRIGHT", h, "TOPRIGHT")
	top:SetHeight(width)
	Gradient(top, "VERTICAL", r, g, b, 0, rimAlpha)
	bottom:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT")
	bottom:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT")
	bottom:SetHeight(width)
	Gradient(bottom, "VERTICAL", r, g, b, rimAlpha, 0)
	-- the sides between the top and the bottom: ADD pieces laid over each other would light the corners twice
	left:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -width)
	left:SetPoint("BOTTOMLEFT", h, "BOTTOMLEFT", 0, width)
	left:SetWidth(width)
	Gradient(left, "HORIZONTAL", r, g, b, rimAlpha, 0)
	right:SetPoint("TOPRIGHT", h, "TOPRIGHT", 0, -width)
	right:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", 0, width)
	right:SetWidth(width)
	Gradient(right, "HORIZONTAL", r, g, b, 0, rimAlpha)
	bloom:Show()
	return bloom
end

-- Sparkles: four bright ones a quarter lap apart, each with a smaller one just behind it, running clockwise round the
-- edge. Each is a chain of Translation steps along the sides (a step's offset stays while the chain runs), timed by
-- length so the speed is even; the place on the edge a sparkle starts from is its phase.
local SPARKS = { 0, 1, 2, 3, 3.9, 0.9, 1.9, 2.9 } -- start, in sides from the top left corner; 5-8 trail 1-4
local LAP = 4 -- seconds for one lap

-- A place on the edge (s in sides, clockwise from the top left corner) as an offset from that corner.
local function EdgePoint(s, side)
	s = s % 4
	if s < 1 then return s * side, 0 end
	if s < 2 then return side, -(s - 1) * side end
	if s < 3 then return side - (s - 2) * side, -side end
	return 0, -side + (s - 3) * side
end

local function SparkBounds(start)
	local bounds = { start }
	local corner = math.floor(start) + 1
	while corner < start + 4 - 1e-6 do
		bounds[#bounds + 1] = corner
		corner = corner + 1
	end
	bounds[#bounds + 1] = start + 4
	return bounds
end

local function BuildSparks(h)
	h.sparks = {}
	for index, start in ipairs(SPARKS) do
		local texture = h:CreateTexture(nil, "OVERLAY")
		texture:SetTexture(SPARK)
		texture:SetBlendMode("ADD")
		local group = texture:CreateAnimationGroup()
		group:SetLooping("REPEAT")
		local bounds = SparkBounds(start)
		local moves = {}
		for step = 1, #bounds - 1 do
			local move = group:CreateAnimation("Translation")
			move:SetOrder(step)
			moves[step] = move
		end
		h.sparks[index] = { texture = texture, group = group, moves = moves, bounds = bounds, start = start, trail = index > 4 }
	end
	return h.sparks
end

local function LayoutSparks(h, side, color, strength, size)
	local sparks = h.sparks or BuildSparks(h)
	local r, g, b = color[1] or 1, color[2] or 1, color[3] or 1
	local head = math.max(6, side * 0.36 * size)
	for _, spark in ipairs(sparks) do
		local texture = spark.texture
		local x, y = EdgePoint(spark.start, side)
		texture:ClearAllPoints()
		texture:SetPoint("CENTER", h, "TOPLEFT", x, y)
		local dot = spark.trail and head * 0.62 or head
		texture:SetSize(dot, dot)
		if spark.trail then
			texture:SetVertexColor(r, g, b, strength * 0.7)
		else
			-- the heads lean to white, as light does at its brightest
			texture:SetVertexColor(r + (1 - r) * 0.5, g + (1 - g) * 0.5, b + (1 - b) * 0.5, strength)
		end
		local bounds = spark.bounds
		for step, move in ipairs(spark.moves) do
			local fromX, fromY = EdgePoint(bounds[step], side)
			local toX, toY = EdgePoint(bounds[step + 1], side)
			-- the last corner of a lap is the start corner again: EdgePoint wraps it to 0
			move:SetOffset(toX - fromX, toY - fromY)
			move:SetDuration((bounds[step + 1] - bounds[step]) / 4 * LAP)
		end
		texture:Show()
	end
	return sparks
end

-- The proc ring: Blizzard's loop flipbook, greyed and tinted; hidden (alpha 0) unless its loop runs, so the whole
-- sheet never shows. Its alpha and flipbook run together for the loop's length.
local function BuildProc(h)
	local texture = h:CreateTexture(nil, "OVERLAY")
	pcall(texture.SetAtlas, texture, PROC_ATLAS)
	texture:SetDesaturated(true)
	texture:SetBlendMode("ADD")
	texture:SetAlpha(0)
	local group = texture:CreateAnimationGroup()
	group:SetLooping("REPEAT")
	local show = group:CreateAnimation("Alpha")
	show:SetFromAlpha(1)
	show:SetToAlpha(1)
	show:SetDuration(1)
	show:SetOrder(1)
	local flip = group:CreateAnimation("FlipBook")
	pcall(function()
		flip:SetFlipBookRows(6)
		flip:SetFlipBookColumns(5)
		flip:SetFlipBookFrames(30)
		flip:SetFlipBookFrameWidth(0)
		flip:SetFlipBookFrameHeight(0)
	end)
	flip:SetDuration(1)
	flip:SetOrder(1)
	h.proc = { texture = texture, group = group }
	return h.proc
end

local function LayoutProc(h, side, color, strength, size)
	local proc = h.proc or BuildProc(h)
	local ring = side * (1 + 0.4 * size)
	proc.texture:ClearAllPoints()
	proc.texture:SetPoint("CENTER", h, "CENTER")
	proc.texture:SetSize(ring, ring)
	proc.texture:SetVertexColor(color[1] or 1, color[2] or 1, color[3] or 1, strength)
	proc.texture:Show()
	return proc
end

-- Pixel lines: eight lines, evenly spaced round the edge, marching clockwise. Four bands outside the edge (top and
-- bottom take the corners), each clipping a slider of line pieces; every slider moves one spacing per step and loops,
-- all with the same step, so a line leaving one band enters the next at the corner. Thickness and gap in whole
-- physical pixels.
local LINES = 8
local function BuildPixel(h)
	h.pixel = {}
	for index = 1, 4 do
		local clip = CreateFrame("Frame", nil, h)
		clip:SetClipsChildren(true)
		local slider = CreateFrame("Frame", nil, clip)
		slider:SetAllPoints(clip)
		local group = slider:CreateAnimationGroup()
		group:SetLooping("REPEAT")
		local move = group:CreateAnimation("Translation")
		h.pixel[index] = { clip = clip, slider = slider, group = group, move = move, pieces = {} }
	end
	return h.pixel
end

local function LayoutPixel(h, side, color, strength, size, px)
	local bands = h.pixel or BuildPixel(h)
	local thick = math.max(1, math.floor(2 * size + 0.5)) * px
	local gap = 2 * px
	local long = side + 2 * (gap + thick) -- top and bottom, corners included
	local short = side + 2 * gap -- left and right
	local lap = 2 * long + 2 * short
	local spacing = lap / LINES
	local length = math.max(px, math.floor(spacing * 0.55 / px + 0.5) * px)
	local step = LAP / LINES
	local starts = { 0, long, long + short, 2 * long + short }
	local a = math.max(0.6, strength)
	for index, band in ipairs(bands) do
		local horizontal = index == 1 or index == 3
		local size1 = horizontal and long or short
		local clip = band.clip
		clip:ClearAllPoints()
		if index == 1 then clip:SetPoint("BOTTOMLEFT", h, "TOPLEFT", -(gap + thick), gap)
		elseif index == 2 then clip:SetPoint("TOPLEFT", h, "TOPRIGHT", gap, gap)
		elseif index == 3 then clip:SetPoint("TOPRIGHT", h, "BOTTOMRIGHT", gap + thick, -gap)
		else clip:SetPoint("BOTTOMRIGHT", h, "BOTTOMLEFT", -gap, -gap) end
		if horizontal then clip:SetSize(long, thick) else clip:SetSize(thick, short) end
		local phase = (-starts[index]) % spacing
		local count = math.ceil((size1 + length) / spacing) + 2
		for k = 1, math.max(count, #band.pieces) do
			local piece = band.pieces[k]
			if k > count then
				if piece then piece:Hide() end
			else
				if not piece then
					piece = band.slider:CreateTexture(nil, "OVERLAY")
					band.pieces[k] = piece
				end
				piece:SetColorTexture(color[1] or 1, color[2] or 1, color[3] or 1, a)
				local u = phase + (k - 2) * spacing - length -- the piece's tail, from the band's start
				piece:ClearAllPoints()
				if index == 1 then piece:SetPoint("TOPLEFT", band.slider, "TOPLEFT", u, 0) piece:SetSize(length, thick)
				elseif index == 2 then piece:SetPoint("TOPLEFT", band.slider, "TOPLEFT", 0, -u) piece:SetSize(thick, length)
				elseif index == 3 then piece:SetPoint("TOPRIGHT", band.slider, "TOPRIGHT", -u, 0) piece:SetSize(length, thick)
				else piece:SetPoint("BOTTOMLEFT", band.slider, "BOTTOMLEFT", 0, u) piece:SetSize(thick, length) end
				piece:Show()
			end
		end
		local dx, dy = 0, 0
		if index == 1 then dx = spacing elseif index == 2 then dy = -spacing elseif index == 3 then dx = -spacing else dy = spacing end
		band.move:SetOffset(dx, dy)
		band.move:SetDuration(step)
		clip:Show()
	end
	return bands
end

local keep = {} -- Apply's scratch: the parts the style keeps (emptied at each Apply)
local WHITE = { 1, 1, 1 } -- the colour without one given; read, never written

local function HideParts(h, keep)
	if h.bloom and not keep.bloom then h.bloom:Hide() end
	if h.sparks and not keep.sparks then for _, spark in ipairs(h.sparks) do spark.texture:Hide() end end
	if h.proc and not keep.proc then h.proc.texture:Hide() end
	if h.pixel and not keep.pixel then for _, band in ipairs(h.pixel) do band.clip:Hide() end end
end

--------------------------------------------------------------------------------
-- Apply / Remove
--------------------------------------------------------------------------------

-- The style actually drawn: Proc without its atlas, and Pulse / Proc under Reduce motion, are the still bloom.
function Glow.Effective(style)
	if not STYLES[style] then style = "soft" end
	if style == "proc" and not Glow.HasAtlas(PROC_ATLAS) then style = "soft" end
	if Reduced() and (style == "pulse" or style == "proc") then style = "soft" end
	return style
end

-- frame: the square the glow goes round (an icon's frame). opts:
--   style     one of STYLE_CHOICES' values ("none" removes the glow)
--   color     { r, g, b }; strength 0..1 (default 0.85); size: the reach, 1 = 0.45 of the icon (0.5..2)
--   iconSize  the icon's side (else the frame's width); gap: units between the edge and the bloom (the dark edge)
--   level     frame levels above the frame (default 2: over the icon and its sweep, under its texts)
--   engine    an engine aura button the frame belongs to: its loops go to the engine (see the header)
--   fixed     the frame sits inside an engine aura button (before `engine` is known): its holder is its own child
--   open      function() -> bool: may the engine button be touched now (else a Reduce motion change waits)
-- Returns the holder (nil when removed).
function Glow.Apply(frame, opts)
	if not frame then return nil end
	opts = opts or {}
	local style = opts.style or "soft"
	if style == "none" or not STYLES[style] then
		Glow.Remove(frame)
		return nil
	end
	local h = HolderFor(frame, opts.fixed or opts.engine ~= nil)
	applied[frame] = opts
	local okLevel, level = pcall(frame.GetFrameLevel, frame)
	if okLevel and type(level) == "number" and not issecret(level) then pcall(h.SetFrameLevel, h, level + (opts.level or 2)) end

	local effective = Glow.Effective(style)
	local reduced = Reduced()
	local color = type(opts.color) == "table" and opts.color or WHITE
	local strength = math.max(0.05, math.min(1, tonumber(opts.strength) or 0.85))
	local size = math.max(0.25, math.min(3, tonumber(opts.size) or 1))
	local px = Glow.PixelSize(frame)
	local side = tonumber(opts.iconSize)
	if not side then
		local ok, width = pcall(frame.GetWidth, frame)
		side = (ok and type(width) == "number" and not issecret(width) and width > 0) and width or 24
	end
	local gap = tonumber(opts.gap) or 0
	local reach = math.max(3, side * 0.45 * size)

	-- A new size restarts the loops (an offset changed under a running step lands on the next lap otherwise). Compared
	-- field by field, side and size to 0.01, the pixel to 0.001 (no key string per call).
	local keySide, keySize, keyPx = math.floor(side * 100 + 0.5), math.floor(size * 100 + 0.5), math.floor(px * 1000 + 0.5)
	local restart = h.keyStyle ~= nil and (h.keyStyle ~= effective or h.keySide ~= keySide or h.keySize ~= keySize or h.keyPx ~= keyPx)
	h.keyStyle, h.keySide, h.keySize, h.keyPx = effective, keySide, keySize, keyPx

	wipe(keep)
	local list = NextList(h)
	if effective == "soft" or effective == "pulse" or effective == "radiant" then
		keep.bloom = true
		local bloom = LayoutBloom(h, side, reach, gap, color, effective == "radiant" and strength * 0.8 or strength, px)
		if effective == "pulse" and not reduced then list[#list + 1] = bloom.pulse end
	end
	if effective == "radiant" or effective == "sparkle" then
		keep.sparks = true
		for _, spark in ipairs(LayoutSparks(h, side, color, strength, size)) do
			if not reduced then list[#list + 1] = spark.group end
		end
	end
	if effective == "proc" then
		keep.proc = true
		list[#list + 1] = LayoutProc(h, side, color, strength, size).group
	end
	if effective == "pixel" then
		keep.pixel = true
		for _, band in ipairs(LayoutPixel(h, side, color, strength, size, px)) do
			if not reduced then list[#list + 1] = band.group end
		end
	end
	HideParts(h, keep)
	h.style, h.effective = style, effective
	SetWanted(h, list, opts.engine, restart)
	h:Show()
	PlayNow(h, h)
	return h
end

function Glow.Remove(frame)
	if not frame then return end
	applied[frame] = nil
	local h = holders[frame]
	if not h then return end
	SetWanted(h, NONE, nil)
	h.style, h.effective, h.keyStyle = nil, nil, nil
	h:Hide()
	if h.pinned then return end -- a fixed holder (an engine button's) stays with its frame
	if not pcall(h.SetParent, h, stash) then
		h.pinned = true -- refused: it stays where it is, hidden, and serves this frame again
		return
	end
	holders[frame] = nil
	h:ClearAllPoints()
	pool[#pool + 1] = h
end

--------------------------------------------------------------------------------
-- Icon motion
--------------------------------------------------------------------------------

local motions = setmetatable({}, { __mode = "k" }) -- frame -> { kind, groups, wanted, handed, engine, opts }

local function BuildMotion(frame, kind)
	local group = frame:CreateAnimationGroup()
	if kind == "breathe" then
		group:SetLooping("BOUNCE")
		local grow = group:CreateAnimation("Scale")
		grow:SetScaleFrom(1, 1)
		grow:SetScaleTo(1.08, 1.08)
		grow:SetDuration(0.8)
		pcall(grow.SetOrigin, grow, "CENTER", 0, 0)
		pcall(grow.SetSmoothing, grow, "IN_OUT")
	elseif kind == "pulse" then
		group:SetLooping("BOUNCE")
		local fade = group:CreateAnimation("Alpha")
		fade:SetFromAlpha(1)
		fade:SetToAlpha(0.7)
		fade:SetDuration(0.8)
		pcall(fade.SetSmoothing, fade, "IN_OUT")
	elseif kind == "bounce" then
		group:SetLooping("BOUNCE")
		local bob = group:CreateAnimation("Translation")
		bob:SetDuration(0.55)
		pcall(bob.SetSmoothing, bob, "IN_OUT")
		group.bob = bob
	elseif kind == "pop" then
		local grow = group:CreateAnimation("Scale")
		grow:SetScaleFrom(0.55, 0.55)
		grow:SetScaleTo(1, 1)
		grow:SetDuration(0.24)
		pcall(grow.SetOrigin, grow, "CENTER", 0, 0)
		pcall(grow.SetSmoothing, grow, "OUT")
		local fade = group:CreateAnimation("Alpha")
		fade:SetFromAlpha(0)
		fade:SetToAlpha(1)
		fade:SetDuration(0.12)
	end
	return group
end

local function MotionShown(frame)
	local m = motions[frame]
	if m then RunShown(m) end
end

local function MotionHidden(frame)
	local m = motions[frame]
	if m then RunHidden(m) end
end

-- frame: what moves (an icon's frame with everything drawn on it); opts: { kind = ANIM_CHOICES' value, iconSize,
-- engine, open } or just the kind. Pop plays when the frame shows (and once now when it was just chosen).
function Glow.Animate(frame, opts)
	if not frame then return end
	if type(opts) == "string" then opts = { kind = opts } end
	opts = opts or {}
	local kind = ANIMS[opts.kind] and opts.kind or "none"
	local m = motions[frame]
	if not m then
		if kind == "none" then return end
		m = { groups = {}, wanted = {}, handed = {}, frame = frame }
		motions[frame] = m
		if not opts.engine then
			-- frames of ours: their loops follow their own visibility
			frame:HookScript("OnShow", MotionShown)
			frame:HookScript("OnHide", MotionHidden)
		end
	end
	m.opts = opts
	local was = m.kind
	m.kind = kind
	if kind == "none" or Reduced() then
		SetWanted(m, NONE, opts.engine)
		return
	end
	local group = m.groups[kind]
	if not group then
		group = BuildMotion(frame, kind)
		m.groups[kind] = group
	end
	if group.bob then
		local side = tonumber(opts.iconSize) or 24
		group.bob:SetOffset(0, math.max(2, math.floor(side * 0.08 + 0.5)))
	end
	local list = NextList(m)
	list[1] = group
	SetWanted(m, list, opts.engine)
	if kind == "pop" then
		-- a one-off for an icon appearing: replayed only when just chosen, so its row's preview shows it
		if was ~= "pop" and Visible(frame) then
			Stop(group)
			Play(group)
		end
		return
	end
	PlayNow(m, frame)
end

function Glow.Stop(frame)
	local m = frame and motions[frame]
	if not m then return end
	m.kind = "none"
	SetWanted(m, NONE, nil)
end

--------------------------------------------------------------------------------
-- Reduce motion changed (UI/Launchers.lua): every glow and motion applied again; engine buttons only while open
--------------------------------------------------------------------------------

local pending = false
-- PLAYER_REGEN_ENABLED only while a refresh waits for combat's end (plan 2026-10-12 Task 29: nothing registered while
-- nothing waits).
local events = CreateFrame("Frame")
local function Open(opts)
	if not opts.engine then return true end
	if InCombatLockdown() then return false end
	if opts.open then
		local ok, open = pcall(opts.open)
		return ok and open == true
	end
	return true
end

function Glow.Refresh()
	pending = false
	local glows, moving = {}, {}
	for frame, opts in pairs(applied) do glows[#glows + 1] = { frame, opts } end
	for frame, m in pairs(motions) do moving[#moving + 1] = { frame, m.opts } end
	for _, entry in ipairs(glows) do
		if Open(entry[2]) then Glow.Apply(entry[1], entry[2]) else pending = true end
	end
	for _, entry in ipairs(moving) do
		local opts = entry[2]
		if opts then
			if Open(opts) then Glow.Animate(entry[1], opts) else pending = true end
		end
	end
	if pending then pcall(events.RegisterEvent, events, "PLAYER_REGEN_ENABLED") else events:UnregisterEvent("PLAYER_REGEN_ENABLED") end
end

events:SetScript("OnEvent", function()
	if pending then Glow.Refresh() end
end)

--------------------------------------------------------------------------------
-- For the harness (docs/harness/glow.lua)
--------------------------------------------------------------------------------

local function Count(list, set)
	local n = 0
	for _, group in ipairs(list or {}) do if set[group] then n = n + 1 end end
	return n
end

function Glow.State(frame)
	local h = frame and holders[frame]
	if not h then return nil end
	return { holder = h, style = h.style, effective = h.effective, shown = h:IsShown(), wanted = #h.wanted,
		playing = Count(h.wanted, playing), handed = Count(h.wanted, h.handed) }
end

function Glow.MotionState(frame)
	local m = frame and motions[frame]
	if not m then return nil end
	return { kind = m.kind, wanted = #m.wanted, playing = Count(m.wanted, playing), handed = Count(m.wanted, m.handed) }
end

function Glow.PoolSize() return #pool end
function Glow.ForgetAtlases() atlasKnown = {} end
Glow.PROC_ATLAS = PROC_ATLAS
