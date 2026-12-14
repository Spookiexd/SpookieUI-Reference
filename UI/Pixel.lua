-- Whole physical pixels (0.99.116): the one pixel helper of SpookieUI. Until 0.99.115 four files had a copy of their own
-- (Combat/SwingTimer.lua, UI/Glow.lua, QoL/XPFrame.lua and, through Glow, the nameplate rings); the map's pins, route
-- dots and badges had none (data-sources/out/map-unify-2026-11-15.md section 8).
--
-- One UI unit is not one pixel: a pixel is PixelUtil.GetPixelToUIUnitFactor() (768 / the screen's physical height) over
-- a region's effective scale. At the preset's UI scale 0.66 a unit is 0.93 px at 1080p, 1.24 px at 1440p and 1.86 px
-- at 2160p, so a size given in units lands on fractions of a pixel and its edges round separately as it moves: the
-- shimmer of small icons during a map zoom. Pixel.Snap rounds a size or an offset to whole pixels of that region.
--
-- Pixel.Size(region): UI units per physical pixel for the region (UIParent when none). Never more than two of
-- UIParent's pixels: an engine aura button styled in its initializeFrame read a tiny effective scale (about 0.07, it
-- was not on its plate yet), and a "one pixel" edge came out about 8 units wide (the user's screenshots, 2026-11-06).
-- Pixel.Snap(value, px, least): value rounded to whole pixels of size px (at least `least` pixels when given).
-- Pixel.Even(value, px): rounded to an even number of pixels (at least two), so a centred icon's middle falls on a
-- pixel edge and both halves are whole.

local _, ns = ...

local Pixel = {}
ns.Pixel = Pixel

local issecret = issecretvalue or function() return false end

local function Positive(value)
	return type(value) == "number" and not issecret(value) and value == value and value > 0 and value < math.huge
end

-- 768 / the screen's physical height (Blizzard's PixelUtil.GetPixelToUIUnitFactor), 1 when the client gives none.
function Pixel.Factor()
	if type(GetPhysicalScreenSize) == "function" then
		local ok, _, height = pcall(GetPhysicalScreenSize)
		if ok and Positive(height) then return 768 / height end
	end
	return 1
end

function Pixel.Size(region)
	local factor = Pixel.Factor()
	region = region or UIParent
	local scale = 1
	if region and region.GetEffectiveScale then
		local ok, value = pcall(region.GetEffectiveScale, region)
		if ok and Positive(value) then scale = value end
	end
	local ui = UIParent and region ~= UIParent and Pixel.Size(UIParent)
	if ui and factor / scale > ui * 2 then return ui * 2 end
	return factor / scale
end

-- A plain, finite number (no NaN, no infinity): what may reach a widget's place or size (0.99.117 hotfix: the client
-- crashed reading memory at -1 with the world map open; a NaN or an infinity in SetPoint / SetSize is such a crash).
function Pixel.Finite(v)
	return type(v) == "number" and not issecret(v) and v == v and v > -math.huge and v < math.huge
end
local Finite = Pixel.Finite

function Pixel.Snap(value, px, least)
	if not Finite(px) or px <= 0 then px = 1 end
	if not Finite(value) then value = 0 end
	local n = math.floor(value / px + 0.5)
	if least and n < least then n = least end
	return n * px
end

function Pixel.Even(value, px)
	if not Finite(px) or px <= 0 then px = 1 end
	if not Finite(value) then value = 0 end
	local n = math.floor(value / px / 2 + 0.5) * 2
	if n < 2 then n = 2 end
	return n * px
end
