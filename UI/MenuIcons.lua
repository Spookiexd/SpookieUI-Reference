-- Menu v3's category and guide icons (docs/specs/2026-10-18-menu-v3-design.md section 3; the model's iconEl in
-- docs/mockups/menu-v3/model-src.html). The user's pick (2026-10-19): Blizzard's cursor glyphs, one atlas each, and for
-- Action bars an action button as Forever draws it with Arcane Shot in it. Blizzard art only, nothing drawn or generated.
-- Drawn 20 (category row), 16 (guide row), 24 (overview line); the caller passes the size.
--
--   ns.MenuIcons.Create(parent, key, size) -> frame   key: an ns.MenuData.ICONS key. The frame is size x size (the row
--        anchors it; its text column never depends on what is drawn). frame.art holds the textures: frame.texture (a
--        glyph), or frame.slot / frame.icon / frame.frame (Action bars). frame:SetOff(off): desaturated at 0.4 alpha, the
--        category row's off look. frame:SetGrow(scale): the art scaled round its centre (the guide rows' unfold, scale
--        0.6 -> 1), the frame's box unchanged.
--   ns.MenuIcons.Missing() -> { atlas names this client lacks }, in menu order; ns.MenuIcons.Count(): how many it checks.
--   /spookie probe menuicons: "menu icons: all N found", or each missing name and what is drawn in its place.
--
-- Every atlas is checked with C_Texture.GetAtlasInfo when drawn: the glyph names come from Forever's atlas table on
-- wago.tools, and that table proves nothing on its own (Forever's UI source has crosshair_inspect_32). So a glyph's _48
-- tries _64 then _32 (the same cursor art at other sizes). Action bars uses the plain UI-HUD-ActionBar-IconFrame / -slot
-- that ActionButtonTemplate.xml uses (0.95.1: the wago.tools -c60 names are not in the 70450 client, the self-test
-- measured it). When nothing in the chain is there the texture stays empty: a blank 20 x 20 in the row, the row's text
-- where it always is.
--
-- Off = free: nothing here runs at load but the probe's registration; textures exist once the window builds its rows.

local _, ns = ...

local I = {}
ns.MenuIcons = I

-- The action button's geometry in the frame atlas's units (spec section 3): the frame's box is 46 x 45 (it carries a
-- shadow at the right and bottom) and anchors at the top left; the icon fills its opening, x 4-39 (35 wide, the same
-- down), cropped 8 % a side as Blizzard crops icons. The slot art fills the square.
local BOX, OPENING_AT, OPENING = 45, 4, 35
local CROP = 0.08
-- A cursor glyph's art has an empty margin round it: the model draws it 2 units past the box on every side.
local GLYPH_BLEED = 2
local OFF_ALPHA = 0.4

local function Known(name)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)
	return info ~= nil
end

-- The names to try for one atlas, the spec's first.
local function Chain(name)
	local base = name:match("^(crosshair_.+)_48$")
	if base then return { name, base .. "_64", base .. "_32" } end
	return { name }
end

-- The first name of the chain this client has, or nil.
local function Resolve(name)
	for _, candidate in ipairs(Chain(name)) do
		if Known(candidate) then return candidate end
	end
end

local function SetAtlasChecked(texture, name)
	local found = Resolve(name)
	if found then texture:SetAtlas(found) end
	return found
end

-- Every atlas name the icons use, in menu order (categories, SpookieUI, the guides): what the probe checks.
local function Names()
	local D, out, seen = ns.MenuData, {}, {}
	if not (D and D.ICONS) then return out end
	local keys = {}
	for _, category in ipairs(D.CATEGORIES or {}) do keys[#keys + 1] = category.icon end
	if D.SPOOKIE then keys[#keys + 1] = D.SPOOKIE.icon end
	for _, guide in ipairs(D.GUIDES or {}) do keys[#keys + 1] = guide end
	local function Add(name) if type(name) == "string" and not seen[name] then seen[name] = true out[#out + 1] = name end end
	for _, key in ipairs(keys) do
		local spec = D.ICONS[key]
		if type(spec) == "table" then Add(spec.slot) Add(spec.frame) else Add(spec) end
	end
	return out
end

local function SetOff(self, off)
	off = off and true or false
	self:SetAlpha(off and OFF_ALPHA or 1)
	for _, texture in ipairs(self.textures) do
		-- The Arcane Shot icon too: an off button reads grey whole, as Blizzard greys an unusable action.
		texture:SetDesaturated(off)
	end
end

local function SetGrow(self, scale)
	-- SetScale(0) is an error in the game; the unfold starts at 0.6 anyway.
	self.art:SetScale(math.max(tonumber(scale) or 1, 0.01))
end

function I.Create(parent, key, size)
	size = size or 20
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(size, size)
	-- The art in a holder centred on the frame, so SetGrow scales it round its centre and the frame's anchor never moves.
	local art = CreateFrame("Frame", nil, f)
	art:SetSize(size, size)
	art:SetPoint("CENTER")
	f.art, f.key, f.size, f.textures = art, key, size, {}
	f.SetOff, f.SetGrow = SetOff, SetGrow
	local D = ns.MenuData
	local spec = D and D.ICONS and D.ICONS[key]
	if type(spec) == "table" then
		local unit = size / BOX
		local slot = art:CreateTexture(nil, "BACKGROUND")
		slot:SetAllPoints()
		SetAtlasChecked(slot, spec.slot)
		local icon = art:CreateTexture(nil, "ARTWORK")
		icon:SetPoint("TOPLEFT", OPENING_AT * unit, -OPENING_AT * unit)
		icon:SetSize(OPENING * unit, OPENING * unit)
		icon:SetTexture(spec.file)
		icon:SetTexCoord(CROP, 1 - CROP, CROP, 1 - CROP)
		local frame = art:CreateTexture(nil, "OVERLAY")
		frame:SetPoint("TOPLEFT")
		frame:SetSize(46 * unit, size)
		SetAtlasChecked(frame, spec.frame)
		f.slot, f.icon, f.frame = slot, icon, frame
		f.textures = { slot, icon, frame }
	elseif type(spec) == "string" then
		local texture = art:CreateTexture(nil, "ARTWORK")
		texture:SetPoint("TOPLEFT", -GLYPH_BLEED, GLYPH_BLEED)
		texture:SetPoint("BOTTOMRIGHT", GLYPH_BLEED, -GLYPH_BLEED)
		SetAtlasChecked(texture, spec)
		f.texture = texture
		f.textures = { texture }
	end
	return f
end

-- The spec's atlas names this client lacks (C_Texture.GetAtlasInfo answers nil), in menu order. A fallback drawn in
-- its place does not take it off the list: the probe says what it is.
function I.Missing()
	local out = {}
	for _, name in ipairs(Names()) do
		if not Known(name) then out[#out + 1] = name end
	end
	return out
end

function I.Count() return #Names() end

ns.Slash.Probe("menuicons", function()
	local missing = I.Missing()
	if #missing == 0 then
		ns.Print(("menu icons: all %d found"):format(I.Count()))
		return
	end
	ns.Print(("menu icons: %d of %d missing"):format(#missing, I.Count()))
	for _, name in ipairs(missing) do
		local drawn = Resolve(name)
		ns.Print(("  %s: %s"):format(name, drawn and ("drawn with " .. drawn) or "nothing drawn (empty)"))
	end
end, "whether this client has every menu icon's atlas")
