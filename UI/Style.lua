-- Look of the options panel: colour and font tokens plus the few drawing helpers every widget shares.
-- Everything is flat colour; there are no texture files behind the panel.

local _, ns = ...

local Style = {}
ns.Style = Style

local MEDIA = "Interface\\AddOns\\SpookieUI\\Media\\"
local FALLBACK_FONT = "Fonts\\FRIZQT__.TTF"

Style.MEDIA = MEDIA
Style.UI_FONT = MEDIA .. "Fonts\\Expressway.ttf"
Style.GAME_FONT = FALLBACK_FONT -- what Blizzard's nameplate cast bar text uses (SystemFont_NamePlateCastBar)

-- The file a text set to "Game font" uses: the game text's font chosen on SpookieUI > Fonts, else Blizzard's own.
function Style.CurrentGameFont()
	local chosen = ns.GameFont and ns.GameFont.File and ns.GameFont.File()
	return type(chosen) == "string" and chosen ~= "" and chosen or Style.GAME_FONT
end

-- Three clearly separated greys, dark to light: rail (header and menu), bg (the page), panel (a section block).
-- The earlier steps of ~0.03 read as one black surface on a real monitor (screenshot 2026-09-22).
Style.colors = {
	rail   = { 0.067, 0.071, 0.078 }, -- header and menu column
	bg     = { 0.110, 0.114, 0.122 }, -- the page behind the sections
	panel  = { 0.153, 0.161, 0.173 }, -- a section block, a menu row under the pointer
	field  = { 0.082, 0.086, 0.094 }, -- inputs and value boxes
	line   = { 0.235, 0.247, 0.267 }, -- hairlines
	text   = { 0.863, 0.871, 0.878 },
	muted  = { 0.522, 0.541, 0.569 },
	accent = { 0.176, 0.765, 0.878 }, -- the logo's cyan: active states only
	onAccent = { 0.043, 0.114, 0.133 }, -- text on a cyan fill
	lineHi = { 0.290, 0.310, 0.337 }, -- a hairline under the pointer
	warn   = { 0.886, 0.651, 0.227 }, -- alias of attention (kept for older code)
	-- v2 (docs/DESIGN.md, 2026-09-28): cyan is what you chose; these say what is true.
	heading   = { 0.604, 0.714, 0.847 }, -- section titles: a calm steel blue (options v3), apart from cyan
	panelHi   = { 0.184, 0.192, 0.208 }, -- a row under the pointer, a pressed button
	hair      = { 0.165, 0.173, 0.184 }, -- hairline between rows, fainter than line
	faint     = { 0.365, 0.380, 0.404 }, -- disabled text and game-setting markers only
	ok        = { 0.435, 0.776, 0.475 }, -- fits now, available, ready
	attention = { 0.886, 0.651, 0.227 }, -- needs you: a conflict, "needs X", next step
	info      = { 0.490, 0.612, 0.769 }, -- later, coming up, new, in your log
	danger    = { 0.878, 0.408, 0.365 }, -- cannot: too high, broken; destructive buttons
}

-- Fonts the cast timer (and later modules) can use. LibSharedMedia fonts are appended when some other
-- addon has already loaded that library; SpookieUI does not ship it.
function Style.GetFonts()
	local fonts = {
		-- The font chosen on SpookieUI > Fonts (Style.SetFont), Friz Quadrata unless changed there. It was labelled
		-- "Blizzard (Friz Quadrata)" and drew Expressway when Fonts said so (options audit 2026-10-18).
		{ value = Style.GAME_FONT, label = "Game font" },
		{ value = MEDIA .. "Fonts\\Expressway.ttf", label = "Expressway" },
		{ value = MEDIA .. "Fonts\\Overpass-Regular.ttf", label = "Overpass" },
		{ value = MEDIA .. "Fonts\\Overpass-SemiBold.ttf", label = "Overpass SemiBold" },
		{ value = "Fonts\\ARIALN.TTF", label = "Arial Narrow" },
		{ value = "Fonts\\skurri.ttf", label = "Skurri" },
		{ value = "Fonts\\MORPHEUS.ttf", label = "Morpheus" },
	}
	local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
	if lsm then
		local seen = {}
		for _, font in ipairs(fonts) do seen[font.label] = true end
		for _, name in ipairs(lsm:List("font")) do
			if not seen[name] then
				fonts[#fonts + 1] = { value = lsm:Fetch("font", name), label = name }
			end
		end
	end
	return fonts
end

-- Status bar textures for modules that restyle bars. "Blizzard" means: leave the bar as Blizzard draws it.
-- Ours are greyscale and take the bar's colour. LibSharedMedia's are appended when that library is around.
Style.BLIZZARD_TEXTURE = "blizzard"

function Style.GetTextures()
	local textures = {
		{ value = Style.BLIZZARD_TEXTURE, label = "Default" },
		{ value = MEDIA .. "Textures\\Flat.png", label = "Flat" },
		{ value = MEDIA .. "Textures\\Smooth.png", label = "Smooth" },
		{ value = MEDIA .. "Textures\\Glaze.png", label = "Glaze" },
		{ value = MEDIA .. "Textures\\Shade.png", label = "Shade" },
		{ value = "Interface\\TargetingFrame\\UI-StatusBar", label = "Classic" },
		{ value = "Interface\\RaidFrame\\Raid-Bar-Hp-Fill", label = "Raid" },
	}
	local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
	if lsm then
		local seen = {}
		for _, texture in ipairs(textures) do seen[texture.label] = true end
		for _, name in ipairs(lsm:List("statusbar")) do
			if not seen[name] then
				textures[#textures + 1] = { value = lsm:Fetch("statusbar", name), label = name }
			end
		end
	end
	return textures
end

-- A FontString with no font errors on SetText, so a font that fails to load falls back to the game font.
-- The API is flagged RequiresValidFontAsset, so a missing file may raise instead of returning false: handle both.
-- "Default" outline on a text of ours, the way the nameplate name gets it (Appearance.lua: ApplyFont with nil
-- flags, which the user found better than every outline, 2026-09-24): the base font object is put on the string
-- first, then the chosen file at the chosen size with the flags that object reports - its halo comes along, the
-- shadow stays the object's own. path nil keeps the object's file.
function Style.ApplyDefaultOutline(fontString, base, size, path)
	if base then pcall(fontString.SetFontObject, fontString, base) end
	Style.SetFont(fontString, path, size, nil)
end

-- flags nil: the string keeps the flags it has (its font object's, so Blizzard's own outline and the nameplate
-- fonts' slug halo stay); "" is explicitly none.
-- The font object PutObject (below) last put on a string; a one-file SetFont takes it off (Style.ApplyNameFont).
local putOn = setmetatable({}, { __mode = "k" })

function Style.SetFont(fontString, path, size, flags)
	putOn[fontString] = nil
	-- "Game font" (Style.GAME_FONT, or no path) is the game text's font chosen on SpookieUI > Fonts (Modules/QoL/GameFont.lua).
	if path == nil or path == Style.GAME_FONT then path = Style.CurrentGameFont() end
	if flags == nil then
		local ok, _, _, current = pcall(fontString.GetFont, fontString)
		flags = ok and current or ""
	end
	local ok, success = pcall(fontString.SetFont, fontString, path or FALLBACK_FONT, size, flags)
	if not ok or success == false then
		fontString:SetFont(FALLBACK_FONT, size, flags)
	end
end

-- "Default" puts Blizzard's own look back at once, so what Blizzard drew is read before the first change and kept
-- (weakly, per region). A Blizzard font string may refuse SetFont (a nameplate name in name-only mode): skipped.
local originals = setmetatable({}, { __mode = "k" })

-- Every module's outline setting is one of these; a boolean from an older version reads as none / thin.
-- "default" (0.14.71): the text's own font object's outline, which for Blizzard's nameplate fonts is the soft
-- "slug" halo no flag can make; Flags returns nil for it and SetFont / ApplyFont then keep what the string has.
Style.OUTLINES = { { value = "default", label = "Default" }, { value = "none", label = "None" }, { value = "thin", label = "Thin" }, { value = "thick", label = "Thick" } }
local FLAGS = { none = "", thin = "OUTLINE", thick = "THICKOUTLINE", [true] = "OUTLINE", [false] = "" }
-- sharp adds MONOCHROME: no anti-aliasing, every glyph edge on whole pixels.
function Style.Flags(outline, sharp)
	if outline == "default" then return nil end
	local flags = FLAGS[outline] or ""
	if sharp then flags = flags == "" and "MONOCHROME" or (flags .. ", MONOCHROME") end
	return flags
end

-- What Blizzard drew a string with, read before our first change: file, size, flags and its font object.
local function Original(fontString)
	local original = originals[fontString]
	if not original then
		local ok, file, fileSize, fileFlags = pcall(fontString.GetFont, fontString)
		local okO, object = pcall(fontString.GetFontObject, fontString)
		original = { file = ok and file or nil, size = fileSize, flags = fileFlags or "",
			object = okO and not issecretvalue(object) and type(object) == "table" and object or nil }
		originals[fontString] = original
	end
	return original
end

-- path nil or "Default": Blizzard's own font file, still at the size and outline asked for (nil keeps Blizzard's).
function Style.ApplyFont(fontString, path, size, flags)
	local original = Original(fontString)
	if path and path ~= Style.BLIZZARD_TEXTURE then
		Style.SetFont(fontString, path, size or original.size or 12, flags or original.flags)
	elseif original.file then
		putOn[fontString] = nil
		pcall(fontString.SetFont, fontString, original.file, size or original.size, flags or original.flags)
	end
end

--------------------------------------------------------------------------------
-- Names in every alphabet (report 20261013-143659: Chinese names drawn as boxes on our plates and unit frames, fine in
-- the tooltip). Blizzard's text fonts are font families (Blizzard_Fonts_Shared Fonts.xml / GameFonts.xml): a member per
-- alphabet - roman FRIZQT__, korean 2002, simplified Chinese ARKai_T, traditional Chinese blei00d, Russian
-- FRIZQT___CYR - and the client draws each glyph from the member of its alphabet. FontString:SetFont puts one file on
-- the string and that is gone: FRIZQT__ (and Expressway) have no Chinese glyphs. A name gets a family of ours instead
-- (CreateFontFamily): the chosen file for roman, Blizzard's files for the other four, at the same height (as Blizzard's
-- nameplate families have them), the same flags. One family per file, size and flags, made once.
--   * "Default" outline is the font object's own look - for the nameplate fonts the "slug" halo, a property of the
--     font definition no flag can give (rulebook): a family of ours cannot carry it. With Blizzard's own file that
--     look is kept by putting Blizzard's family itself back on the string (every alphabet, the halo) and the size
--     by text height (slug glyphs scale cleanly); with another file and "Default" the name keeps the one-file SetFont
--     as before (the halo, no Chinese) - pick an outline (None / Thin / Thick) for both.
--   * SetFontObject resets what the string drew with: its colour, shadow and justification are read before and put
--     back after, so Blizzard's yellow player name and its reaction colours stay.
--   * Unverified in game (CreateFontFamily from addon code on Forever, the alphabet files present in its client): a
--     failed family falls back to SetFont, as before.
--------------------------------------------------------------------------------

local NAME_ALPHABETS = {
	{ "korean", "Fonts\\2002.TTF" }, { "simplifiedchinese", "Fonts\\ARKai_T.ttf" },
	{ "traditionalchinese", "Fonts\\blei00d.TTF" }, { "russian", "Fonts\\FRIZQT___CYR.TTF" },
}
local nameFamilies, familyCount = {}, 0
local familyOf = setmetatable({}, { __mode = "k" }) -- family -> its members (Style.FamilyMembers)

-- The family for a name in file at size with flags; nil when the client makes none (no CreateFontFamily, refused).
function Style.NameFamily(file, size, flags)
	if type(CreateFontFamily) ~= "function" or type(file) ~= "string" or type(size) ~= "number" then return nil end
	size = math.floor(size * 100 + 0.5) / 100
	flags = flags or ""
	local key = file .. "|" .. size .. "|" .. flags
	local known = nameFamilies[key]
	if known ~= nil then return known or nil end
	local members = { { alphabet = "roman", file = file, height = size, flags = flags } }
	for _, a in ipairs(NAME_ALPHABETS) do members[#members + 1] = { alphabet = a[1], file = a[2], height = size, flags = flags } end
	familyCount = familyCount + 1
	local ok, family = pcall(CreateFontFamily, "SpookieUINameFont" .. familyCount, members)
	family = ok and not issecretvalue(family) and type(family) == "table" and family or nil
	nameFamilies[key] = family or false
	if family then familyOf[family] = members end
	return family
end
-- A family of ours (Friendly.lua's health-name copy keeps it as it is, no SetFont after it), with its members.
function Style.FamilyMembers(object) return object ~= nil and familyOf[object] or nil end

-- A font object on a string with its colour, shadow and justification kept; false when refused.
local function PutObject(fontString, object)
	-- Already on it (0.90.12: every plate pass asks again, and the colour/shadow read-back and SetFontObject's relayout
	-- made a new friendly plate 0.72 ms instead of 0.41 - /spookie probe friendly, Orgrimmar 2026-10-13): when we put
	-- this object on and the string still has it, nothing to do. Blizzard changes a plate name's font only by
	-- SetFontObject (Blizzard_NamePlateUnitFrame.lua), which shows here as another object.
	if putOn[fontString] == object then
		local okNow, now = pcall(fontString.GetFontObject, fontString)
		if okNow and now == object then return true end
	end
	local function Num(...) for i = 1, select("#", ...) do local v = select(i, ...) if issecretvalue(v) or type(v) ~= "number" then return false end end return true end
	local okC, r, g, b, a = pcall(fontString.GetTextColor, fontString)
	local okS, sx, sy = pcall(fontString.GetShadowOffset, fontString)
	local okSC, sr, sg, sb, sa = pcall(fontString.GetShadowColor, fontString)
	local okH, justifyH = pcall(fontString.GetJustifyH, fontString)
	local okV, justifyV = pcall(fontString.GetJustifyV, fontString)
	if not pcall(fontString.SetFontObject, fontString, object) then return false end
	if okC and Num(r, g, b) then pcall(fontString.SetTextColor, fontString, r, g, b, Num(a) and a or 1) end
	if okS and Num(sx, sy) then pcall(fontString.SetShadowOffset, fontString, sx, sy) end
	if okSC and Num(sr, sg, sb) then pcall(fontString.SetShadowColor, fontString, sr, sg, sb, Num(sa) and sa or 1) end
	if okH and type(justifyH) == "string" then pcall(fontString.SetJustifyH, fontString, justifyH) end
	if okV and type(justifyV) == "string" then pcall(fontString.SetJustifyV, fontString, justifyV) end
	putOn[fontString] = object
	return true
end

-- Style.ApplyFont for a name: path nil or "Default" is Blizzard's own file; flags nil is "Default" outline. slug: the
-- string is a nameplate text whose own font is Blizzard's slug family (its height is set by SetTextHeight).
-- What the names ended on since login (/spookie probe friendly): Blizzard's family, ours, one file kept for the halo,
-- one file because the string refused a font object.
local nameStats = { blizzard = 0, family = 0, halo = 0, refused = 0 }
function Style.NameFontStats()
	return ("Blizzard's family %d, ours %d, one file for the halo %d, one file (refused) %d"):format(nameStats.blizzard,
		nameStats.family, nameStats.halo, nameStats.refused)
end

-- Han or kana in a name (UTF-8 lead bytes E3-E9: U+3000-U+9FFF). Blizzard's nameplate fonts are "slug" families,
-- and in game (report 20261013-172324, Undercity) their slug drawing shows traditional Chinese as boxes: "名字 姓氏"
-- in boxes on the plate, drawn right by the target frame (a family of ours) and the tooltip. Korean (EA-ED) and the
-- Chinese both scripts share were fine on the slug fonts. Such a name gets a family of ours, outlined, not the halo.
local function PlainText(fontString)
	local ok, text = pcall(fontString.GetText, fontString)
	return ok and not issecretvalue(text) and type(text) == "string" and text or nil
end
local function HasHan(fontString)
	local text = PlainText(fontString)
	return text ~= nil and text:find("[\227-\233]") ~= nil
end

-- Letters a one-file custom font has no glyphs for (report 2026-10-21, Orgrimmar: "Имя Фамилия" in boxes on a plate,
-- the guild line under it in Cyrillic): Cyrillic (UTF-8 lead bytes D0-D4: U+0400-U+052F), kana, Han and Hangul
-- (E3-ED: U+3000-U+D7FF). Blizzard's families draw them from their own members; a one-file SetFont draws boxes. A
-- secret text is never read: false (the string keeps its look).
local function OtherAlphabet(fontString)
	local text = PlainText(fontString)
	return text ~= nil and text:find("[\208-\212\227-\237]") ~= nil
end
Style.OtherAlphabet = OtherAlphabet

function Style.ApplyNameFont(fontString, path, size, flags, slug)
	local original = Original(fontString)
	local custom = path ~= nil and path ~= Style.BLIZZARD_TEXTURE
	if slug and not custom and HasHan(fontString) then
		slug = false
		flags = flags or "OUTLINE" -- Blizzard's plate names are SystemFont_NamePlate_Outlined
		if size == nil then size = original.size end
	end
	-- Blizzard's own look back (nothing asked): its family as it was.
	if not custom and size == nil and flags == nil and original.object and PutObject(fontString, original.object) then
		nameStats.blizzard = nameStats.blizzard + 1
		return
	end
	if flags == nil then
		if not custom and slug and original.object then
			if PutObject(fontString, original.object) then
				if size then pcall(fontString.SetTextHeight, fontString, size) end
				nameStats.blizzard = nameStats.blizzard + 1
				return
			end
		elseif custom then
			-- 0.99.2: the one file only for a plate name (the slug halo) whose text that file can draw; a Cyrillic,
			-- Korean or Chinese plate name, and every other name (no halo to keep: the object's own flags), get a family.
			-- A plate is styled again on every hand-out, so the next name on it is looked at again.
			if slug and not OtherAlphabet(fontString) then
				nameStats.halo = nameStats.halo + 1
				return Style.ApplyFont(fontString, path, size, nil) -- the halo kept, one file (see above)
			end
			flags = slug and "OUTLINE" or original.flags -- Blizzard's plate names are SystemFont_NamePlate_Outlined
		end
	end
	local file = custom and (path == Style.GAME_FONT and Style.CurrentGameFont() or path) or original.file
	local family = file and Style.NameFamily(file, size or original.size or 12, flags or original.flags)
	if family and PutObject(fontString, family) then
		nameStats.family = nameStats.family + 1
		return
	end
	nameStats.refused = nameStats.refused + 1
	Style.ApplyFont(fontString, path, size, flags)
end

-- Style.ApplyDefaultOutline for a name of ours (the guild line): Blizzard's file keeps the base family itself (every
-- alphabet, the halo) at the size by text height; another file as ApplyDefaultOutline does.
function Style.ApplyDefaultNameOutline(fontString, base, size, path)
	if path == nil or path == Style.GAME_FONT then path = Style.CurrentGameFont() end
	-- A guild in Han script: a family of ours, outlined (the slug fonts' boxes, Style.ApplyNameFont).
	if path == FALLBACK_FONT and HasHan(fontString) then
		local family = Style.NameFamily(FALLBACK_FONT, size, "OUTLINE")
		if family and PutObject(fontString, family) then return end
	end
	if base and path == FALLBACK_FONT and PutObject(fontString, base) then
		pcall(fontString.SetTextHeight, fontString, size)
		return
	end
	-- Another file (SpookieUI > Fonts' game font) and a guild in Cyrillic, Korean or Chinese: that file for roman,
	-- Blizzard's for the rest, outlined (the halo needs the one file, which draws boxes for them).
	if OtherAlphabet(fontString) then
		local family = Style.NameFamily(path, size, "OUTLINE")
		if family and PutObject(fontString, family) then return end
	end
	Style.ApplyDefaultOutline(fontString, base, size, path)
end

-- Which look a name or guild line needs for its text: "han" (a family of ours even on Blizzard's slug fonts), "other"
-- (a family when the file is not Blizzard's), "" (any). A reused line is styled again when this changes.
function Style.AlphabetKey(fontString)
	if HasHan(fontString) then return "han" end
	return OtherAlphabet(fontString) and "other" or ""
end

-- The font of `source` onto `copy`, a string of ours drawn over it (Friendly.lua's health in the name), without cutting a
-- family to one file. Report 2026-10-21: the copies of a Cyrillic name drew boxes while the name itself (at alpha 0
-- under them) and its guild line had every alphabet - the copy took the source's object, then a one-file SetFont of the
-- file GetFont answered whenever the copy's size read differently from the source's (the source's size is set by
-- SetTextHeight). Now: a source that draws with its font object (the object's file and flags) gives the copy that
-- object, and its size stays SetTextHeight's (the caller's); only a source carrying a file of its own on top of the
-- object (a custom file kept for the halo) is copied as one file, as it draws. Returns the object (or false), the file,
-- and true when the copy draws with the object (false: one file).
function Style.CopyFont(source, copy)
	local okO, object = pcall(source.GetFontObject, source)
	object = okO and not issecretvalue(object) and type(object) == "table" and object or nil
	local ok, file, size, flags = pcall(source.GetFont, source)
	local function Plain(v, kind) return not issecretvalue(v) and type(v) == kind and v or nil end
	file, size, flags = ok and Plain(file, "string") or nil, ok and Plain(size, "number") or nil, ok and Plain(flags, "string") or ""
	local own = false -- the source draws with its object: one we put on (PutObject), or the object's own file
	if object then
		-- the file alone is compared: a name's outline and size come with its object or its family (ApplyNameFont), and
		-- how the engine spells the flags of a slug object is not known
		local okF, oFile = pcall(object.GetFont, object)
		own = putOn[source] == object or file == nil or (okF and Plain(oFile, "string") == file)
		pcall(copy.SetFontObject, copy, object)
	end
	putOn[copy] = nil
	local oneFile = not own and file and size and true or false
	if oneFile then pcall(copy.SetFont, copy, file, size, flags) end
	return object or false, file, object ~= nil and not oneFile
end

-- Style.SetFont for a text that can hold another player's name or words (cast target names, damage meter names, the
-- chat copy box): the same file, size and flags for roman, Blizzard's Korean, Chinese and Russian files for the rest,
-- as one family (Style.NameFamily, made once per file, size and flags). The string's colour, shadow and justification
-- stay (PutObject). A client that makes no family, or a string that refuses one, gets the one-file SetFont as before.
-- flags nil: the string's current flags. Returns true when the family went on.
function Style.SetFontAllAlphabets(fontString, path, size, flags)
	if path == nil or path == Style.GAME_FONT then path = Style.CurrentGameFont() end
	if flags == nil then
		local ok, _, _, current = pcall(fontString.GetFont, fontString)
		flags = ok and not issecretvalue(current) and type(current) == "string" and current or ""
	end
	local family = type(size) == "number" and Style.NameFamily(path, size, flags)
	if family and PutObject(fontString, family) then return true end
	Style.SetFont(fontString, path, size, flags)
	return false
end

-- A media path in another addon's folder draws nothing while that addon is off or missing (0.99.6: Spookie's swing timer
-- and damage meter had BigWigs' BantoBar, a black bar for every friend without BigWigs): such a path gives fallback.
-- Ours, Blizzard's and a loaded addon's are kept.
function Style.OwnMedia(path, fallback)
	if type(path) ~= "string" then return path end
	local addon = path:match("^[Ii]nterface[\\/][Aa]dd[Oo]ns[\\/]([^\\/]+)[\\/]")
	if not addon or addon == "SpookieUI" then return path end
	local IsLoaded = C_AddOns and C_AddOns.IsAddOnLoaded
	local ok, loaded = false, false
	if IsLoaded then ok, loaded = pcall(IsLoaded, addon) end
	if ok and loaded then return path end
	return fallback
end

function Style.ApplyTexture(texture, path)
	if not texture then return end
	path = Style.OwnMedia(path, nil) -- another addon's, while it is off: Blizzard's own
	local original = originals[texture]
	if not original then
		local okA, atlas = pcall(texture.GetAtlas, texture)
		local okT, file = pcall(texture.GetTexture, texture)
		-- an empty atlas is none: SetAtlas("") later would blank Blizzard's art instead of putting it back
		local function Some(value) return value ~= nil and ((issecretvalue and issecretvalue(value)) or value ~= "") end
		original = { atlas = (okA and Some(atlas)) and atlas or nil, file = (okT and Some(file)) and file or nil }
		originals[texture] = original
	end
	if path and path ~= Style.BLIZZARD_TEXTURE then
		texture:SetTexture(path)
	elseif original.atlas then
		texture:SetAtlas(original.atlas)
	elseif original.file then
		texture:SetTexture(original.file)
	end
end

function Style.ApplyBarTexture(bar, path)
	local ok, texture = pcall(bar.GetStatusBarTexture, bar)
	if ok and texture then Style.ApplyTexture(texture, path) end
end

function Style.Color(key)
	local c = Style.colors[key]
	return c[1], c[2], c[3]
end

-- Shared colour and money helpers (one copy for every file; the plain-Lua ones are in Core.lua).

-- "|cffrrggbb" for a colour: r, g, b (0..1), or one table { r, g, b } / { r = , g = , b = }.
function ns.Hex(r, g, b)
	if type(r) == "table" then r, g, b = r[1] or r.r, r[2] or r.g, r[3] or r.b end
	return ("|cff%02x%02x%02x"):format(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

-- A class's colour as r, g, b from its class file ("HUNTER"); when it is not a plain class name or not known, the
-- fallback r, g, b given (nil without one). RAID_CLASS_COLORS first (no call), then C_ClassColor.
local function ClassRGB(classFile)
	classFile = ns.Plain(classFile, "string")
	if not classFile then return nil end
	local colors = rawget(_G, "RAID_CLASS_COLORS")
	local color = type(colors) == "table" and colors[classFile] or nil
	if (type(color) ~= "table" or type(color.r) ~= "number") and C_ClassColor and C_ClassColor.GetClassColor then
		local ok, found = pcall(C_ClassColor.GetClassColor, classFile)
		color = ok and found or nil
	end
	if type(color) ~= "table" then return nil end
	if type(color.r) == "number" then return color.r, color.g, color.b end
	if type(color.GetRGB) == "function" then
		local r, g, b = color:GetRGB()
		if type(r) == "number" and type(g) == "number" and type(b) == "number" then return r, g, b end
	end
	return nil
end
function ns.ClassColor(classFile, fr, fg, fb)
	local r, g, b = ClassRGB(classFile)
	if r then return r, g, b end
	return fr, fg, fb
end

-- Copper as the game writes money (coin icons, "1,234g"), rounded to whole copper; "-" for no number, a sign for less
-- than nothing.
function ns.Money(copper)
	copper = ns.Plain(copper, "number")
	if not copper then return "-" end
	copper = math.floor(copper + 0.5)
	if copper < 0 then return "-" .. GetMoneyString(-copper, true) end
	return GetMoneyString(copper, true)
end

function Style.Solid(parent, layer, colorKey, alpha)
	local tex = parent:CreateTexture(nil, layer or "BACKGROUND")
	local r, g, b = Style.Color(colorKey)
	tex:SetColorTexture(r, g, b, alpha or 1)
	return tex
end

-- 1px frame around `parent`. Returns an object with SetColor(colorKey) and SetShown(bool).
function Style.Border(parent, colorKey, layer)
	local edges = {}
	for i, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local tex = Style.Solid(parent, layer or "BORDER", colorKey)
		if side == "TOP" or side == "BOTTOM" then
			tex:SetPoint(side .. "LEFT")
			tex:SetPoint(side .. "RIGHT")
			tex:SetHeight(1)
		else
			tex:SetPoint("TOP" .. side)
			tex:SetPoint("BOTTOM" .. side)
			tex:SetWidth(1)
		end
		edges[i] = tex
	end
	local border = {}
	function border:SetColor(key)
		local r, g, b = Style.Color(key)
		for _, tex in ipairs(edges) do tex:SetColorTexture(r, g, b, 1) end
	end
	function border:SetRGBA(r, g, b, a)
		for _, tex in ipairs(edges) do tex:SetColorTexture(r, g, b, a or 1) end
	end
	function border:SetShown(shown)
		for _, tex in ipairs(edges) do tex:SetShown(shown) end
	end
	function border:SetThickness(units) -- for a parent whose scale changes: one screen pixel is 1 / its scale
		edges[1]:SetHeight(units) edges[2]:SetHeight(units)
		edges[3]:SetWidth(units) edges[4]:SetWidth(units)
	end
	return border
end

-- A window from PortraitFrameTemplate / ButtonFrameTemplate: its NineSlice (frameLevel 500 in the template) lies over
-- all the window's content, and its edge pieces span the corners' size - the 2026-10-07 self-test found rows near an
-- edge "covered" by them. For a window whose content sits inside its edges (an inset): the border at the window's own
-- level, under every child, over the window's own background. Again on every show (rulebook: frame levels).
function Style.SinkBorder(window)
	local slice = type(window) == "table" and window.NineSlice
	if type(slice) ~= "table" or type(slice.SetFrameLevel) ~= "function" then return end
	pcall(slice.SetFrameLevel, slice, window:GetFrameLevel())
end

-- Makes a frame on Blizzard's tooltip plate (TooltipBackdropTemplate) readable over any text; returns the frame. The template paints its
-- middle at full strength, but that piece's art (Tooltip-NineSlice-Center) is itself see-through, alpha 195 of 255 all
-- over: 24 % of what lies behind comes through, and over the quest objectives a card's own lines could not be read
-- (report 20261217-000030). No SetBackdropColor goes above the art, so a fill in the plate's own colour lies under it:
-- the middle piece's rectangle, on the border's own frame (that frame sits at the card's level, and equal levels draw
-- in no set order) in the lowest sublevel - border and fill come and go together. Blizzard's own tooltips have had the
-- same backing since 0.99.0 (Modules/Tooltips/Tooltips.lua, Background opacity); ours follow that setting, so a card and
-- a tooltip side by side look alike. Where it is 0 (Blizzard's look, or Tooltips off) a card keeps the standard 90.
-- Every card, list and button of ours on that plate goes through here: docs/harness/solidplate.lua fails on one that does
-- not. (It takes the frame rather than making it: a report names a frame by the file that created it.)
local PLATE_OPACITY = 90
local plateFills, plateAlpha = setmetatable({}, { __mode = "k" }), PLATE_OPACITY / 100
function Style.SetPlateOpacity(percent)
	percent = tonumber(percent) or 0
	plateAlpha = (percent > 0 and math.min(percent, 100) or PLATE_OPACITY) / 100
	for fill in pairs(plateFills) do fill:SetAlpha(plateAlpha) end
end

function Style.SolidPlate(frame)
	local slice = rawget(frame, "NineSlice")
	local center = type(slice) == "table" and rawget(slice, "Center") or nil
	local fill = (center and slice or frame):CreateTexture(nil, "BACKGROUND", nil, -8)
	if center then
		fill:SetAllPoints(center)
	else -- no such piece: the same rectangle, 3 in from the edge
		fill:SetPoint("TOPLEFT", 3, -3)
		fill:SetPoint("BOTTOMRIGHT", -3, 3)
	end
	local color = rawget(_G, "TOOLTIP_DEFAULT_BACKGROUND_COLOR")
	local r, g, b = 0.09, 0.09, 0.188
	if type(color) == "table" and color.GetRGB then r, g, b = color:GetRGB() end
	fill:SetColorTexture(r, g, b, 1)
	fill:SetAlpha(plateAlpha)
	plateFills[fill] = true
	frame.plateFill = fill
	return frame
end

function Style.Text(parent, size, colorKey, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY")
	Style.SetFont(fs, Style.UI_FONT, size or 12, "")
	fs:SetTextColor(Style.Color(colorKey or "text"))
	return fs
end
