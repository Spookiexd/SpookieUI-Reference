-- New for you (docs/mockups/new-for-you/card.html, card-off.png, card-undone.png; the user, 2026-11-15: friends ran the
-- Quality of life setup once and seldom open the options, so new features never reached them). After an update that
-- brings something that changes what the player sees (Data/NewForYou.lua), a small card shows once at login: one row
-- per new thing - a before and after picture, one short line, and its On / Off switch, or Undo for a default that
-- changed. v2 (2026-11-29): one card per item, each pick saved at once; What's new's button and /spookie newcards show them again.
--
-- When it shows: at login (What's new's OnEnable, late in the module order), 6 s in, out of combat and once the
-- setup window is gone (looked at again every 10 s, 60 times at most; not shown by then: at the next login), for the
-- list's entries newer than the last version the account saw and not newer than this build. A fresh install starts at
-- its own version (nothing is new to it); an install from before the card starts at Data/NewForYou.lua's FIRST.
-- The Off setup never sees it (the coordinator for the user, 2026-11-15: Off is no SpookieUI look at all), nor a
-- player none of whose rows is on (no feature on, no default change applied): its versions are marked seen and
-- nothing is built. Nor does it show over the options window. The card itself is built only when it shows.
--
-- Default changes: a version may list defaults that changed (Data/NewForYou.lua defaults). For the profile in use,
-- once per version, each one is applied where the value is still that setup's old default - a value the player set
-- is never touched - and kept for Undo (SpookieUIDB.newForYou.undo[profile][version]). Run when the character's
-- profile is put in place (Profiles.OnResolved: before the modules start at a normal login; later, with ns.SetOption,
-- when the client knew the name only after the login). Undo puts the old value back if the setting still has the
-- new one; Redo the new one.
--
-- Saved (SpookieUIDB.newForYou, account-wide): seen (the newest version whose card showed or had nothing), base (where
-- this account started), applied[profile] (the newest version whose default changes ran for that profile), undo, last
-- (the versions the last card showed, for What's new's button).
--
-- Layout and motion: the v2 cards, under "The cards" below (one item per card, the screen dimmed behind it).

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
local Guard = ns.Guard("new for you")

local NFY = {}
ns.NewForYou = NFY

local TRIES, RETRY, FIRST_WAIT = 60, 10, 6

local Copy, Same = ns.Copy, ns.Same

local function Data() return ns.Data and ns.Data.NewForYou or { LIST = {} } end
local function Compare(a, b) return ns.Profiles and ns.Profiles.CompareVersions(a, b) or 0 end
local function IsVersion(text) return type(text) == "string" and text:match("^%d+%.%d+%.%d+$") ~= nil end

--------------------------------------------------------------------------------
-- Saved state
--------------------------------------------------------------------------------

function NFY.Record()
	if type(SpookieUIDB) ~= "table" then return { applied = {}, undo = {} } end
	local rec = SpookieUIDB.newForYou
	if type(rec) ~= "table" then
		local start = ns.freshInstall and ns.VERSION or Data().FIRST or ns.VERSION
		rec = { seen = start, base = start }
		SpookieUIDB.newForYou = rec
	end
	if not IsVersion(rec.seen) then rec.seen = ns.VERSION end
	if not IsVersion(rec.base) then rec.base = rec.seen end
	-- answered: the newest version whose card was closed with Done (or had nothing for this player). Until then the card
	-- shows at every login (the user, 2026-11-15: a card closed without a choice must come back). Records from 0.99.118-
	-- 0.99.120 have none: they start at base, so a card shown then without Done (its pictures were black) comes back.
	if rec.answered ~= nil and not IsVersion(rec.answered) then rec.answered = nil end
	if type(rec.applied) ~= "table" then rec.applied = {} end
	if type(rec.undo) ~= "table" then rec.undo = {} end
	return rec
end

-- The profile the live settings belong to (Profiles.lua), else one name for all.
local function ProfileName()
	local name = type(SpookieUIDB) == "table" and SpookieUIDB.liveProfile
	return type(name) == "string" and name or "-"
end

local function Base() return ns.BaseOfChoice(ns.SetupChoice()) end

-- The list's entries newer than `after` and not newer than this build, newest first.
function NFY.EntriesAfter(after)
	local out = {}
	for _, entry in ipairs(Data().LIST or {}) do
		if type(entry) == "table" and IsVersion(entry.version) and Compare(entry.version, ns.VERSION) <= 0
			and (after == nil or Compare(entry.version, after) > 0) then
			out[#out + 1] = entry
		end
	end
	table.sort(out, function(a, b) return Compare(a.version, b.version) > 0 end)
	return out
end

local function Entry(version)
	for _, entry in ipairs(Data().LIST or {}) do
		if type(entry) == "table" and entry.version == version then return entry end
	end
end

-- A feature row the player can have: its module there (and for this class) and the key one of its settings.
local function FeatureUsable(feature)
	local def = ns.modules[feature.module]
	if not def or ns.WrongClass(def) then return false end
	local db = SpookieUIDB and SpookieUIDB.modules and SpookieUIDB.modules[feature.module]
	-- needs: another setting that must be on for this one to show anything (the XP overview: the XP bar itself)
	if type(db) == "table" and feature.needs and not db[feature.needs] then return false end
	return type(db) == "table" and db[feature.key] ~= nil
end

--------------------------------------------------------------------------------
-- Default changes
--------------------------------------------------------------------------------

local loginDone = false -- the modules have started (What's new's OnEnable ran NFY.OnLogin)
local appliedNow = false -- the default changes ran in this session
local shownNow = false   -- the card showed at this session's login (once per session however often the login runs)

local function From(rec) return rec.answered or rec.base end

-- The items this profile has answered (SpookieUIDB.newForYou.done[profile][key]): a profile's settings are what a card
-- changes, so a card is answered per profile - characters sharing one see it once, one with its own profile sees it
-- too. The account-wide list of 0.99.278-0.99.281 (keys at the top level) is dropped: each profile is asked again.
-- 0.99.292 (the user, 2026-11-30: every card came back on My Character): a profile's name changes (a new setup makes
-- "My Character's UI, 30 Nov" over "..., 5 Nov"), so answers are now kept per character (doneChar[Name-Realm]): once
-- per character, after that it is in Options. A character's first record takes the answers of its old profiles: the
-- one in use and every one named after the character.
function NFY.Done(create)
	local rec = NFY.Record()
	if type(rec.done) ~= "table" then rec.done = {} end
	for key, value in pairs(rec.done) do if type(value) ~= "table" then rec.done[key] = nil end end
	if type(rec.doneChar) ~= "table" then rec.doneChar = {} end
	local char = ns.CharacterKey()
	local mine = rec.doneChar[char]
	if type(mine) ~= "table" then
		mine = {}
		local name, profile = ns.PlayerName(), ProfileName()
		for owner, list in pairs(rec.done) do
			local named = type(name) == "string" and name ~= "?" and owner:find(name, 1, true) == 1
			if owner == profile or named then for key in pairs(list) do mine[key] = true end end
		end
		if create or next(mine) then rec.doneChar[char] = mine end
	end
	return mine
end

-- A setup made now (UI/Setup.lua ApplySettings) answers every card up to this build for this character: the setup
-- already gave each feature its value (setup = {...}), so nothing on them is new to it (the user, 2026-11-30: a new
-- character that picked Quality of life got every card after the reload).
function NFY.AnswerAll()
	local mine = NFY.Done(true)
	for _, entry in ipairs(NFY.EntriesAfter(nil)) do
		for _, list in ipairs({ entry.features or {}, entry.defaults or {} }) do
			for _, thing in ipairs(list) do
				mine[entry.version .. ":" .. tostring(thing.module) .. "." .. tostring(thing.key)] = true
			end
		end
	end
end

-- The undo records of this profile for a version (a list, possibly empty).
function NFY.Undos(version)
	local rec = NFY.Record()
	local mine = rec.undo[ProfileName()]
	return type(mine) == "table" and type(mine[version]) == "table" and mine[version] or {}
end

local function Set(module, key, value)
	if loginDone then
		ns.SetOption(module, key, Copy(value))
	else
		SpookieUIDB.modules[module][key] = Copy(value) -- the modules start after this and read it
	end
end

-- The default changes of every version newer than the profile's last run, oldest first: where the value is still the
-- setup's old default it takes today's, and an undo record is kept. entries: given by the harness; else the list's.
function NFY.ApplyDefaults(entries)
	if type(SpookieUIDB) ~= "table" or type(SpookieUIDB.modules) ~= "table" then return 0 end
	local rec = NFY.Record()
	local profile = ProfileName()
	local from = rec.applied[profile] or rec.base
	entries = entries or NFY.EntriesAfter(from)
	local base, count = Base(), 0
	for i = #entries, 1, -1 do
		local entry = entries[i]
		for _, change in ipairs(entry.defaults or {}) do
			local def = ns.modules[change.module]
			local live = SpookieUIDB.modules[change.module]
			local old = type(change.old) == "table" and change.old[base]
			if def and type(live) == "table" and old ~= nil then
				local new = ns.ChosenDefaults(def)[change.key]
				if new ~= nil and not Same(new, old) and Same(live[change.key], old) then
					Set(change.module, change.key, new)
					rec.undo[profile] = type(rec.undo[profile]) == "table" and rec.undo[profile] or {}
					local list = rec.undo[profile][entry.version] or {}
					rec.undo[profile][entry.version] = list
					list[#list + 1] = { module = change.module, key = change.key, old = Copy(old), new = Copy(new) }
					count = count + 1
				end
			end
		end
	end
	if not rec.applied[profile] or Compare(ns.VERSION, rec.applied[profile]) > 0 then rec.applied[profile] = ns.VERSION end
	appliedNow = true
	return count
end

-- The undo record of a change, found by module and key, and whether the setting holds the new value now.
local function UndoState(undo)
	local live = SpookieUIDB.modules[undo.module]
	if type(live) ~= "table" then return nil end
	return Same(live[undo.key], undo.new)
end

-- Undo (the old value back, while the setting still has the new one) or Redo (the new one again).
function NFY.Undo(undo)
	if UndoState(undo) then ns.SetOption(undo.module, undo.key, Copy(undo.old)) return true end
	return false
end
function NFY.Redo(undo)
	local live = SpookieUIDB.modules[undo.module]
	if type(live) == "table" and Same(live[undo.key], undo.old) then ns.SetOption(undo.module, undo.key, Copy(undo.new)) return true end
	return false
end

if ns.Profiles and ns.Profiles.OnResolved then
	ns.Profiles.OnResolved(function()
		local ok, err = pcall(NFY.ApplyDefaults)
		if not ok then ns.HandleError(err) end
	end)
end

--------------------------------------------------------------------------------
--------------------------------------------------------------------------------
-- The cards (v2, the user 2026-11-29; mockup https://claude.ai/artifact/XzU7xDHXLTXme27atFvAYa)
--------------------------------------------------------------------------------

-- One item at a time, so nobody thinks one click answers them all. The rest of the screen goes dark (a black wash with
-- darker edges, 250 ms; an addon cannot blur the game). A card: a header band "NEW FEATURE" in cyan (the user's colour
-- here, by their call, against the cyan-only-for-active rule) with one light sweep over it; the name, one line; the
-- two pictures side by side - left "As before", right "New" - and a click on one picks it (a white ring slides there,
-- 180 ms; the other picture greys out). Continue saves the pick at once (a reload in the middle loses nothing) and the
-- card slides out left; the next one rises in 320 ms later. Esc keeps the item as it is and goes on. A pick that needs
-- a reload (thing.reload) asks for it once, after the last card.

-- v3 (the user, 2026-11-30; mockup https://claude.ai/artifact/V1uxhTGzddvTbswHj6qGXu): a bigger card; what the feature
-- is (line) and what you get (gets, one per row); each picture the whole screen at one scale (16:9); nothing picked
-- for the player - round marks, empty until a click, Continue waits for one; pointing at the New picture shows the
-- window big (thing.zoom).
local W_CARD, PAD = 760, 22
local HEAD_H = 46
local TILE_GAP = 16
local TILE_W = (W_CARD - 2 * PAD - TILE_GAP) / 2
local SHOT_W = TILE_W - 2
local SHOT_H = math.floor(SHOT_W * 9 / 16)
local CAP_H = 50
local TILE_H = 2 + SHOT_H + CAP_H
local BTN_H = 26
local GET_H = 19
local ZOOM_W = 420
local WIDE_BOTTOM = 576 / 1024 -- a wide picture file (thing.wide): 1024 x 1024 holding its 16:9 picture in the top 576
local OLD_TOP, OLD_BOTTOM = 0.125 * 192 / 256, 0.875 * 192 / 256 -- an older 256 x 256 file with a 4:3 picture: its 16:9 middle
local MARK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"

local issecret = issecretvalue or function() return false end
local dim, card, ask
local queue, pos, replay, needReload = nil, 0, false, false
local closing = false -- our own Hide: not an Esc

local function Key(item)
	local thing = item.feature or item.change
	return item.version .. ":" .. tostring(thing.module) .. "." .. tostring(thing.key)
end

local function OnValue(f) if f.on ~= nil then return f.on end return true end
local function OffValue(f) if f.off ~= nil then return f.off end return false end

-- Whether the item stands on its new side now.
local function IsNew(item)
	if item.feature then
		local db = SpookieUIDB.modules[item.feature.module]
		return type(db) == "table" and Same(db[item.feature.key], OnValue(item.feature)) or false
	end
	return UndoState(item.undo) and true or false
end

local function SetNew(item, wanted)
	if IsNew(item) == wanted then return false end
	if item.feature then
		ns.SetOption(item.feature.module, item.feature.key, Copy(wanted and OnValue(item.feature) or OffValue(item.feature)))
	elseif wanted then
		NFY.Redo(item.undo)
	else
		NFY.Undo(item.undo)
	end
	return true
end

-- The player's own name, whole and first, for the names picture (a secret name: an example).
local function OwnNames()
	local ok, first, surname = pcall(UnitName, "player")
	if not ok or issecret(first) or type(first) ~= "string" or first == "" then return "My Character", "Spookie" end
	if issecret(surname) or type(surname) ~= "string" or surname == "" then surname = nil end
	local whole = surname and (first .. " " .. surname) or first
	local one = first:match("^%s*(%S+)") or first
	if whole == one then whole = one .. " Dog" end -- a name with no surname still shows the difference
	return whole, one
end

-- Drawn pictures (thing.scene), instead of files.
local Scenes = {}
function Scenes.names(shot, new)
	-- one drawing per kind: a tile shows the XP card, then the One name card (0.99.284: the names card found the XP drawing)
	shot.scenes = shot.scenes or {}
	shot.scene = shot.scenes.names
	if not shot.scene then
		local s = CreateFrame("Frame", nil, shot)
		s:SetAllPoints()
		s.back = s:CreateTexture(nil, "BACKGROUND")
		s.back:SetAllPoints()
		s.back:SetColorTexture(1, 1, 1, 1)
		s.back:SetGradient("VERTICAL", CreateColor(0.12, 0.16, 0.13, 1), CreateColor(0.23, 0.29, 0.23, 1))
		s.bar = s:CreateTexture(nil, "ARTWORK")
		s.bar:SetColorTexture(0.10, 0.48, 0.16, 1)
		s.bar:SetSize(120, 10)
		s.bar:SetPoint("CENTER", 0, -8)
		s.name = Style.Text(s, 15, "text")
		s.name:SetTextColor(0.50, 0.82, 1)
		s.name:SetShadowOffset(1, -1)
		s.name:SetPoint("BOTTOM", s.bar, "TOP", 0, 4)
		shot.scenes.names = s
		shot.scene = s
	end
	local whole, one = OwnNames()
	shot.scene.name:SetText(new and one or whole)
end

-- A round mark: an empty ring until picked, then a dot in it.
local function Circle(parent, layer, sub, size, key)
	local t = Style.Solid(parent, layer, key)
	t:SetDrawLayer(layer, sub)
	t:SetSize(size, size)
	t:SetPoint("CENTER")
	local mask = parent:CreateMaskTexture()
	mask:SetTexture(MARK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
	mask:SetAllPoints(t)
	t:AddMaskTexture(mask)
	return t
end

local function Tile(parent, new)
	local tile = CreateFrame("Button", nil, parent)
	tile:SetSize(TILE_W, TILE_H)
	tile.back = Style.Solid(tile, "BACKGROUND", "panel")
	tile.back:SetAllPoints()
	tile.edge = Style.Border(tile, "line")
	tile.shot = CreateFrame("Frame", nil, tile)
	tile.shot:SetSize(SHOT_W, SHOT_H)
	tile.shot:SetPoint("TOPLEFT", 1, -1)
	Style.Solid(tile.shot, "BACKGROUND", "field"):SetAllPoints()
	tile.tex = tile.shot:CreateTexture(nil, "ARTWORK")
	tile.tex:SetAllPoints()
	local sep = Style.Solid(tile, "BORDER", "hair")
	sep:SetHeight(1)
	sep:SetPoint("TOPLEFT", tile.shot, "BOTTOMLEFT")
	sep:SetPoint("TOPRIGHT", tile.shot, "BOTTOMRIGHT")
	local over = CreateFrame("Frame", nil, tile.shot)
	over:SetAllPoints()
	over:SetFrameLevel(tile.shot:GetFrameLevel() + 5)
	tile.tagBack = over:CreateTexture(nil, "ARTWORK")
	tile.tagBack:SetPoint("TOPLEFT", 6, -6)
	tile.tagBack:SetHeight(16)
	tile.tag = Style.Text(over, 11, new and "onAccent" or "text")
	tile.tag:SetPoint("TOPLEFT", tile.tagBack, "TOPLEFT", 6, -2)
	tile.tag:SetText(new and "NEW" or "AS BEFORE")
	if new then tile.tagBack:SetColorTexture(Style.Color("accent")) else tile.tagBack:SetColorTexture(0, 0, 0, 0.65) end
	tile.tagBack:SetWidth(math.ceil(tile.tag:GetStringWidth() or 40) + 12)
	tile.box = CreateFrame("Frame", nil, tile)
	tile.box:SetSize(20, 20)
	tile.box:SetPoint("BOTTOMLEFT", 12, (CAP_H - 20) / 2)
	tile.box.ring = Circle(tile.box, "ARTWORK", 0, 20, "faint")
	Circle(tile.box, "ARTWORK", 1, 16, "panel")
	tile.box.dot = Circle(tile.box, "ARTWORK", 2, 10, "accent")
	tile.label = Style.Text(tile, 14, "text")
	tile.label:SetPoint("TOPLEFT", tile, "BOTTOMLEFT", 44, CAP_H - 9)
	tile.sub = Style.Text(tile, 12, "muted")
	tile.sub:SetPoint("TOPLEFT", tile.label, "BOTTOMLEFT", 0, -3)
	tile.sub:SetWidth(TILE_W - 56)
	tile.sub:SetJustifyH("LEFT")
	tile.sub:SetWordWrap(false)
	tile:SetScript("OnEnter", function(self)
		if not self.picked then self.edge:SetColor("lineHi") self.box.ring:SetColorTexture(Style.Color("muted")) end
		if self.OnZoom then self.OnZoom(true) end
	end)
	tile:SetScript("OnLeave", function(self)
		if not self.picked then self.edge:SetColor("line") self.box.ring:SetColorTexture(Style.Color("faint")) end
		if self.OnZoom then self.OnZoom(false) end
	end)
	return tile
end

-- picked: true (this one), false (the other one is), nil (none yet)
local function PaintTile(tile, picked)
	tile.picked = picked == true
	tile.box.dot:SetShown(picked == true)
	tile.box.ring:SetColorTexture(Style.Color(picked and "accent" or "faint"))
	tile.edge:SetColor(picked and "accent" or "line")
	tile:SetAlpha(picked == false and 0.6 or 1)
end

local function Enter(frame)
	Motion.Stop(frame, "move")
	frame:SetAlpha(0)
	frame:Show()
	Motion.Run(frame, "move", 0.28, 0, function(p)
		frame:SetAlpha(p)
		frame:ClearAllPoints()
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40 - 12 * (1 - p))
	end, function()
		frame:SetAlpha(1)
		frame:ClearAllPoints()
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	end, Motion.EaseOut)
end

local function Leave(frame, done)
	Motion.Run(frame, "move", 0.2, 0, function(p)
		frame:SetAlpha(1 - p)
		frame:ClearAllPoints()
		frame:SetPoint("CENTER", UIParent, "CENTER", -28 * p, 40)
	end, function()
		closing = true
		frame:Hide()
		closing = false
		frame:SetAlpha(1)
		if done then done() end
	end, function(t) return t * t end)
end

local function Dim(show)
	if not dim then
		dim = CreateFrame("Frame", "SpookieUINewForYouDim", UIParent)
		dim:SetAllPoints(UIParent)
		dim:SetFrameStrata("HIGH")
		dim:SetFrameLevel(1)
		dim:EnableMouse(true) -- no click through to the world while a card waits
		-- never left blocking the screen: a click on it with no card up takes it away
		dim:SetScript("OnMouseDown", function()
			if not (card and card:IsShown()) and not (ask and ask:IsShown()) then NFY.Close() end
		end)
		local wash = dim:CreateTexture(nil, "BACKGROUND")
		wash:SetAllPoints()
		wash:SetColorTexture(0, 0, 0, 0.5)
		local function Edge(side)
			local t = dim:CreateTexture(nil, "BORDER")
			t:SetColorTexture(1, 1, 1, 1)
			local dark, clear = CreateColor(0, 0, 0, 0.5), CreateColor(0, 0, 0, 0)
			if side == "LEFT" or side == "RIGHT" then
				t:SetPoint("TOP" .. side) t:SetPoint("BOTTOM" .. side)
				t:SetWidth(UIParent:GetWidth() * 0.28)
				if side == "LEFT" then t:SetGradient("HORIZONTAL", dark, clear) else t:SetGradient("HORIZONTAL", clear, dark) end
			else
				t:SetPoint(side .. "LEFT") t:SetPoint(side .. "RIGHT")
				t:SetHeight(UIParent:GetHeight() * 0.28)
				if side == "BOTTOM" then t:SetGradient("VERTICAL", dark, clear) else t:SetGradient("VERTICAL", clear, dark) end
			end
		end
		Edge("LEFT") Edge("RIGHT") Edge("TOP") Edge("BOTTOM")
		dim:Hide()
	end
	Motion.Stop(dim, "fade")
	if show then
		if not dim:IsShown() then dim:SetAlpha(0) dim:Show() end
		local from = dim:GetAlpha()
		Motion.Run(dim, "fade", 0.25, 0, function(p) dim:SetAlpha(from + (1 - from) * p) end, function() dim:SetAlpha(1) end, Motion.EaseOut)
	elseif dim:IsShown() then
		local from = dim:GetAlpha()
		Motion.Run(dim, "fade", 0.25, 0, function(p) dim:SetAlpha(from * (1 - p)) end, function() dim:Hide() dim:SetAlpha(1) end)
	end
end

local Present, Answer, Finish

local function Build()
	card = CreateFrame("Frame", "SpookieUINewForYou", UIParent)
	card:SetWidth(W_CARD)
	card:SetFrameStrata("HIGH")
	card:SetFrameLevel(100)
	card:SetToplevel(true)
	card:SetClampedToScreen(true)
	card:EnableMouse(true)
	card:Hide()
	Style.Solid(card, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(card, "line", "OVERLAY")

	local head = CreateFrame("Frame", nil, card)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(HEAD_H)
	head:SetClipsChildren(true)
	Style.Solid(head, "BACKGROUND", "rail"):SetAllPoints()
	local glow = head:CreateTexture(nil, "BORDER")
	glow:SetAllPoints()
	glow:SetColorTexture(1, 1, 1, 1)
	local r, g, b = Style.Color("accent")
	glow:SetGradient("HORIZONTAL", CreateColor(r, g, b, 0.22), CreateColor(r, g, b, 0.02))
	local bar = Style.Solid(head, "ARTWORK", "accent")
	bar:SetPoint("TOPLEFT") bar:SetPoint("BOTTOMLEFT") bar:SetWidth(3)
	local under = Style.Solid(head, "ARTWORK", "accent", 0.45)
	under:SetPoint("BOTTOMLEFT") under:SetPoint("BOTTOMRIGHT") under:SetHeight(1)
	card.kind = Style.Text(head, 26, "accent")
	card.kind:SetPoint("LEFT", PAD, -1)
	card.version = Style.Text(head, 11, "muted")
	card.version:SetPoint("RIGHT", -PAD, -2)
	-- one light sweep over the band as the card comes in
	card.shine = CreateFrame("Frame", nil, head)
	card.shine:SetSize(120, HEAD_H)
	for i = 1, 2 do
		local t = card.shine:CreateTexture(nil, "OVERLAY")
		t:SetColorTexture(1, 1, 1, 1)
		t:SetSize(60, HEAD_H)
		local clear, lit = CreateColor(0.67, 0.92, 0.98, 0), CreateColor(0.67, 0.92, 0.98, 0.22)
		if i == 1 then t:SetPoint("LEFT") t:SetGradient("HORIZONTAL", clear, lit) else t:SetPoint("RIGHT") t:SetGradient("HORIZONTAL", lit, clear) end
	end
	card.head = head

	card.name = Style.Text(card, 20, "text")
	card.name:SetPoint("TOPLEFT", PAD, -(HEAD_H + 14))
	card.line = Style.Text(card, 13, "muted")
	card.line:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -4)
	card.line:SetWidth(W_CARD - 2 * PAD)
	card.line:SetJustifyH("LEFT")
	card.line:SetWordWrap(true)

	-- what you get: one row each on a rail
	card.gets = CreateFrame("Frame", nil, card)
	card.gets:SetWidth(W_CARD - 2 * PAD)
	Style.Solid(card.gets, "BACKGROUND", "rail"):SetAllPoints()
	Style.Border(card.gets, "hair")
	card.getsRows = {}

	card.tiles = CreateFrame("Frame", nil, card)
	card.tiles:SetSize(W_CARD - 2 * PAD, TILE_H)
	card.old, card.new = Tile(card.tiles, false), Tile(card.tiles, true)
	card.old:SetPoint("TOPLEFT")
	card.new:SetPoint("TOPRIGHT")

	-- the New picture big beside the card while pointed at (thing.zoom)
	card.zoom = CreateFrame("Frame", nil, card)
	card.zoom:SetFrameLevel(card:GetFrameLevel() + 40)
	card.zoom:SetClampedToScreen(true)
	Style.Solid(card.zoom, "BACKGROUND", "field"):SetAllPoints()
	Style.Border(card.zoom, "line", "OVERLAY")
	card.zoom.tex = card.zoom:CreateTexture(nil, "ARTWORK")
	card.zoom.tex:SetPoint("TOPLEFT", 1, -1)
	card.zoom.tex:SetPoint("BOTTOMRIGHT", -1, 1)
	card.zoom:Hide()
	card.new.OnZoom = function(on)
		local z = card.item and (card.item.feature or card.item.change).zoom
		if not (on and type(z) == "table") then card.zoom:Hide() return end
		card.zoom.tex:SetTexture(z.file)
		card.zoom.tex:SetTexCoord(0, z.w or 1, 0, z.h or 1)
		card.zoom:SetSize(ZOOM_W, math.floor(ZOOM_W * (z.ratio or 1)))
		card.zoom:ClearAllPoints()
		card.zoom:SetPoint("LEFT", card, "RIGHT", 12, 0)
		card.zoom:Show()
	end

	card.hair = Style.Solid(card, "BORDER", "hair")
	card.hair:SetHeight(1)
	card.answers = Widgets.Answers(card, { main = "Continue", height = BTN_H, onMain = Guard(function()
		if card.item and card.pick ~= nil then Answer(card.pick) end
	end) })
	card.answers:Set("Continue", nil)
	card.answers:SetPoint("BOTTOMLEFT", PAD, 16)
	card.hint = Style.Text(card, 12, "muted")
	card.hint:SetPoint("LEFT", card.answers, "RIGHT", 14, 0)
	-- the user, 2026-11-30: say that the choice is not final
	card.later = Style.Text(card, 12, "text")
	card.later:SetPoint("BOTTOMRIGHT", -PAD, 16 + BTN_H / 2 + 1)
	card.later:SetText("You can change this any time in Options")
	card.esc = Style.Text(card, 12, "muted")
	card.esc:SetPoint("TOPRIGHT", card.later, "BOTTOMRIGHT", 0, -2)
	card.esc:SetText("Esc keeps it as it is")

	local function Pick(new)
		card.pick = new
		if new == nil then
			PaintTile(card.old, nil) PaintTile(card.new, nil)
		else
			PaintTile(card.old, not new) PaintTile(card.new, new)
		end
		local ready = new ~= nil
		card.answers.main:SetEnabled(ready)
		card.answers.main:SetAlpha(ready and 1 or 0.45)
		card.hint:SetText(not ready and "Pick one to continue" or new and "It will be on" or "Nothing changes")
	end
	card.Pick = Pick
	card.old:SetScript("OnClick", function() Pick(false) end)
	card.new:SetScript("OnClick", function() Pick(true) end)

	-- Esc (UISpecialFrames hides it): the item stays as it is, the next one comes
	tinsert(UISpecialFrames, "SpookieUINewForYou")
	card:SetScript("OnHide", function()
		Motion.Stop(card, "move")
		card:SetAlpha(1)
		if closing or not card.item then return end
		C_Timer.After(0, Guard(function() if card.item and not card:IsShown() then Answer(IsNew(card.item), true) end end))
	end)
end

local function BuildAsk()
	ask = CreateFrame("Frame", "SpookieUINewForYouReload", UIParent)
	ask:SetSize(340, 112)
	ask:SetFrameStrata("HIGH")
	ask:SetFrameLevel(100)
	ask:EnableMouse(true)
	ask:Hide()
	Style.Solid(ask, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(ask, "line", "OVERLAY")
	local title = Style.Text(ask, 18, "text")
	title:SetPoint("TOPLEFT", PAD, -16)
	title:SetText("Reload to finish")
	local line = Style.Text(ask, 12, "muted")
	line:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	line:SetText("One of your choices needs a reload.")
	local function Done(reload)
		closing = true ask:Hide() closing = false
		Dim(false)
		if reload then ReloadUI() end
	end
	ask.answers = Widgets.Answers(ask, { main = "Reload", other = "Later", height = BTN_H,
		onMain = Guard(function() Done(true) end), onOther = Guard(function() Done(false) end) })
	ask.answers:Set("Reload", "Later")
	ask.answers:SetPoint("BOTTOMLEFT", PAD, 14)
	tinsert(UISpecialFrames, "SpookieUINewForYouReload")
	ask:SetScript("OnHide", function() if not closing then Dim(false) end end)
end

local function Gets(list)
	local rows = card.getsRows
	local n = type(list) == "table" and #list or 0
	for i = 1, math.max(n, #rows) do
		local row = rows[i]
		if i <= n and not row then
			row = CreateFrame("Frame", nil, card.gets)
			row:SetSize(W_CARD - 2 * PAD - 28, GET_H)
			row:SetPoint("TOPLEFT", 14, -10 - (i - 1) * GET_H)
			local dot = Style.Solid(row, "ARTWORK", "accent")
			dot:SetSize(5, 5)
			dot:SetPoint("LEFT", 0, 0)
			row.text = Style.Text(row, 13, "text")
			row.text:SetPoint("LEFT", 13, 0)
			row.text:SetWordWrap(false)
			rows[i] = row
		end
		if row then
			row:SetShown(i <= n)
			if i <= n then row.text:SetText(list[i]) end
		end
	end
	card.gets:SetShown(n > 0)
	return n > 0 and (20 + n * GET_H) or 0
end

local function Height(getsH)
	local lineH = math.ceil(card.line:GetStringHeight() or 16)
	if lineH ~= lineH or lineH < 16 then lineH = 16 end
	local top = HEAD_H + 16 + 22 + 4 + lineH + 12
	if getsH > 0 then
		card.gets:ClearAllPoints()
		card.gets:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, -top)
		card.gets:SetHeight(getsH)
		top = top + getsH + 16
	end
	card.tiles:ClearAllPoints()
	card.tiles:SetPoint("TOPLEFT", card, "TOPLEFT", PAD, -top)
	local y = top + TILE_H + 16
	card.hair:ClearAllPoints()
	card.hair:SetPoint("TOPLEFT", card, "TOPLEFT", 1, -y)
	card.hair:SetPoint("TOPRIGHT", card, "TOPRIGHT", -1, -y)
	card:SetHeight(y + 1 + 16 + BTN_H + 16)
end

local function Picture(tile, thing, new)
	local file = new and thing.after or thing.before
	if tile.shot.scene then tile.shot.scene:Hide() end
	if type(thing.scene) == "string" and Scenes[thing.scene] then
		tile.tex:Hide()
		Scenes[thing.scene](tile.shot, new)
		tile.shot.scene:Show()
	else
		tile.tex:SetShown(type(file) == "string")
		if type(file) == "string" then tile.tex:SetTexture(file) end
		if thing.wide then tile.tex:SetTexCoord(0, 1, 0, WIDE_BOTTOM) else tile.tex:SetTexCoord(0, 1, OLD_TOP, OLD_BOTTOM) end
	end
end

function Present(index)
	pos = index
	local item = queue and queue[index]
	if not item then return Finish() end
	if not card then Build() end
	card.item = item
	local thing = item.feature or item.change
	card.kind:SetText(item.feature and "NEW FEATURE" or "NEW DEFAULT")
	card.version:SetText("SpookieUI " .. tostring(item.version))
	card.name:SetText(thing.name or "")
	card.line:SetText(thing.line or "")
	card.old.label:SetText(thing.oldTitle or (item.feature and "Keep it as it is" or "As you had it"))
	card.new.label:SetText(thing.newTitle or (item.feature and "Turn it on" or "New default"))
	card.old.sub:SetText(thing.oldSub or "")
	card.new.sub:SetText(thing.newSub or "")
	Picture(card.old, thing, false)
	Picture(card.new, thing, true)
	card.zoom:Hide()
	card.Pick(nil)
	Height(Gets(thing.gets))
	Enter(card)
	card.shine:ClearAllPoints()
	card.shine:SetPoint("LEFT", card.head, "LEFT", -120, 0)
	Motion.Run(card.shine, "sweep", 1.0, 0.35, function(p)
		card.shine:ClearAllPoints()
		card.shine:SetPoint("LEFT", card.head, "LEFT", -120 + (W_CARD + 240) * p, 0)
	end, nil, Motion.EaseOut)
end

-- The player's pick for the card in front: saved at once, then the next card.
function Answer(new, escaped)
	local item = queue and queue[pos]
	if not item then return end
	if SetNew(item, new) and (item.feature or item.change).reload then needReload = true end
	local rec = NFY.Record()
	local mine = NFY.Done(true)
	mine[Key(item)] = true
	card.item = nil
	local function Next() C_Timer.After(escaped and 0.1 or 0.32, Guard(function() Present(pos + 1) end)) end
	if escaped or not card:IsShown() then Next() else Leave(card, Next) end
end

function Finish()
	queue = nil
	if not replay then
		local rec = NFY.Record()
		if Compare(ns.VERSION, From(rec)) > 0 then rec.answered = ns.VERSION end
	end
	if needReload then
		needReload = false
		if not ask then BuildAsk() end
		Enter(ask)
	else
		Dim(false)
	end
end

-- What the cards show for these versions (newest first): every usable feature, then every applied default change.
-- all: also the ones already answered (What's new's button, /spookie newcards).
function NFY.Items(versions, all)
	local rec = NFY.Record()
	local done = NFY.Done(false)
	local items = {}
	for _, version in ipairs(versions or {}) do
		local entry = Entry(version)
		if entry then
			for _, feature in ipairs(entry.features or {}) do
				if FeatureUsable(feature) then items[#items + 1] = { version = version, feature = feature } end
			end
			for _, undo in ipairs(NFY.Undos(version)) do
				for _, change in ipairs(entry.defaults or {}) do
					if change.module == undo.module and change.key == undo.key then
						items[#items + 1] = { version = version, change = change, undo = undo }
						break
					end
				end
			end
		end
	end
	if all then return items end
	local open = {}
	for _, item in ipairs(items) do if not done[Key(item)] then open[#open + 1] = item end end
	return open
end

local function Close()
	queue = nil
	if card and card:IsShown() then card.item = nil closing = true card:Hide() closing = false end
	if ask and ask:IsShown() then closing = true ask:Hide() closing = false end
	Dim(false)
end
NFY.Close = Close

-- The cards for these versions (newest first), one by one. Returns whether any shows. all: answered ones too.
function NFY.Show(versions, all)
	local items = NFY.Items(versions, all)
	if #items == 0 then return false end
	if queue then Close() end
	queue, replay, needReload = items, all and true or false, false
	if ns.Panel and ns.Panel.Window and ns.Panel.Window() and ns.Panel.Window():IsShown() then ns.Panel.Window():Hide() end
	Dim(true)
	C_Timer.After(0.15, Guard(function() if queue == items then Present(1) end end))
	return true
end

function NFY.Card() return card end
function NFY.Ask() return ask end
function NFY.Current() return queue and queue[pos] end

--------------------------------------------------------------------------------
-- At login, and again from What's new
--------------------------------------------------------------------------------

local function Versions(entries)
	local out = {}
	for _, entry in ipairs(entries) do out[#out + 1] = entry.version end
	return out
end

-- Free to show: out of combat, the setup window and the options window gone (review 0.99.118).
local function Ready()
	if InCombatLockdown() then return false end
	local setup = ns.Setup and ns.Setup.Window and ns.Setup.Window()
	if setup and setup:IsShown() then return false end
	local window = ns.Panel and ns.Panel.Window and ns.Panel.Window()
	if window and window:IsShown() then return false end
	return true
end

-- The versions the cards would show again (What's new's button): the last ones shown, else the newest with something.
function NFY.Latest()
	local rec = NFY.Record()
	if type(rec.last) == "table" and #rec.last > 0 and #NFY.Items(rec.last, true) > 0 then return rec.last end
	for _, entry in ipairs(NFY.EntriesAfter(nil)) do
		if #NFY.Items({ entry.version }, true) > 0 then return { entry.version } end
	end
	return nil
end

function NFY.Reopen()
	local versions = NFY.Latest()
	if not versions then return false end
	return NFY.Show(versions, true)
end

-- /spookie newcards: every card there is, again (to try the cards; picks are saved as always).
ns.Slash.Register("newcards", function() Guard(function()
	local all = Versions(NFY.EntriesAfter(nil))
	if not NFY.Show(all, true) then print("|cff2dc3e0SpookieUI|r: no new-feature cards for this character.") end
end)() end, "show every new-feature card again")

-- PLAYER_LOGIN, from What's new's OnEnable (the modules have started).
function NFY.OnLogin()
	loginDone = true
	local rec = NFY.Record()
	-- the client knew this character only after the modules started: the profile's default changes now
	if not appliedNow and ns.Profiles and ns.Profiles.Resolved and ns.Profiles.Resolved() then NFY.ApplyDefaults() end
	-- every version since this account started, less what this profile answered (per profile, 0.99.282: the user's
	-- second character, with a profile of its own, never got the card the first one answered)
	local due = Versions(NFY.EntriesAfter(rec.base))
	if #NFY.Items(due) == 0 or Base() == "neutral" then
		if Compare(ns.VERSION, rec.seen) > 0 then rec.seen = ns.VERSION end
		if Compare(ns.VERSION, From(rec)) > 0 then rec.answered = ns.VERSION end
		return
	end
	local tries = 0
	local function Try()
		if shownNow then return end
		if not Ready() then
			tries = tries + 1
			if tries < TRIES then C_Timer.After(RETRY, Guard(Try)) end
			return
		end
		rec.seen, rec.last = ns.VERSION, due
		if NFY.Show(due) then shownNow = true end
	end
	C_Timer.After(FIRST_WAIT, Guard(Try))
end

-- The harness's seam (docs/harness/newforyou.lua): the session flags back to a login's.
function NFY.ResetSession() loginDone, appliedNow, shownNow = false, false, false end
