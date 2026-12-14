-- The in-game self-test: /spookie selftest [all | group | id | wave N | list | report | stop].
-- Why: the harness (docs/harness.js) runs our Lua against stubs and cannot see frame levels, atlases, fonts or what is
-- drawn over what - 0.70.x shipped an empty LFG panel because an InsetFrameTemplate painting (useParentLevel) sat
-- above our content and the harness passed. These tests run in the real client, read the real frames and take
-- screenshots, one command for the whole list; the player sends the screenshots and the chat report back.
--
-- A test (registered by its module's test file, Tests/*.lua in the load-on-demand addon SpookieUI_Tests):
--   ns.SelfTest.Add({ id = "lfg.quests", group = "Guide", title = "Dungeon quests", wave = 3, run = function(T) ... end })
-- run(T) runs as a coroutine: T:Wait(seconds) yields, a C_Timer resumes it. Tests run one after another; each one's
-- restores (T:Open, T:Restore, T:SaveValue, T:SetOption) run when it ends, fails, errors or combat stops the run.
-- Never in combat: refused at the start, stopped (and restored) when combat starts. Nothing here touches a secure
-- frame. Geometry is read with GetScaledRect (screen units), every number through issecretvalue.
-- Blizzard windows are never opened from here: a test that needs one calls T:NeedWindow(key) and skips while it is
-- closed; after the pass a guided pass asks for each such window in turn and runs its tests again once it is open.
-- The last run's report: SpookieUIDB.selfTest, a pass kept as its id (and /spookie selftest report, a copyable window).
local _, ns = ...

local SelfTest = {}
ns.SelfTest = SelfTest

local Guard = ns.Guard("self-test")
local issecret = issecretvalue or function() return false end

local tests, byId = {}, {}
local run -- the run in progress: { list, index, token, test, co, T, shots, results, ... }

local PREFIX = "|cff2dc3e0SpookieUI selftest:|r "
local LINE_MAX = 190
local CHAT_FAILS = 5 -- failures shown in chat per test; the rest are in the report
local GAP = 0.3 -- seconds between two tests (their restores settle)
local SHOT_SETTLE = 0.4 -- before a screenshot: layout and motion settle
local SHOT_TIMEOUT = 3 -- seconds to wait for SCREENSHOT_SUCCEEDED / FAILED
local COVER_ALPHA = 0.5 -- a region more transparent than this does not count as covering
local STRATA = { WORLD = 0, BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
local SKIP = {} -- the error value T:Skip raises

--------------------------------------------------------------------------------
-- The settings guard (the user 2026-12-02: "..."): every module's settings are copied when
-- a run starts (SpookieUIDB.modules, records - ns.RECORDS - left out) and compared when it ends, after every test's own
-- restores. A setting that differs is put back at once (its module refreshed) and reported as a failure "settings
-- guard", so a test that forgot a restore is found and never costs the player a setting. A key that did not exist at
-- the start (a module filled in its defaults) is only noted.
--------------------------------------------------------------------------------

local DeepCopy, SameValue = ns.Copy, ns.Same

local function SettingsCopy()
	local copy = {}
	local mods = SpookieUIDB and SpookieUIDB.modules
	for id, db in pairs(type(mods) == "table" and mods or {}) do
		if type(db) == "table" then
			local m = {}
			for key, value in pairs(db) do
				if not (ns.RECORDS and ns.RECORDS[key]) then m[key] = { v = DeepCopy(value) } end
			end
			copy[id] = m
		end
	end
	return copy
end

-- Puts back what changed; returns the changed "module.key" names and the new ones.
local function SettingsRestore(copy)
	local changed, added = {}, {}
	local mods = SpookieUIDB and SpookieUIDB.modules
	if type(copy) ~= "table" or type(mods) ~= "table" then return changed, added end
	for id, saved in pairs(copy) do
		local db = mods[id]
		if type(db) == "table" then
			local touched = false
			for key, entry in pairs(saved) do
				if not SameValue(entry.v, db[key]) then
					db[key] = DeepCopy(entry.v)
					changed[#changed + 1] = id .. "." .. tostring(key)
					touched = true
				end
			end
			for key in pairs(db) do
				if saved[key] == nil and not (ns.RECORDS and ns.RECORDS[key]) then added[#added + 1] = id .. "." .. tostring(key) end
			end
			if touched and ns.RefreshModule then pcall(ns.RefreshModule, id) end
		end
	end
	table.sort(changed)
	table.sort(added)
	return changed, added
end

local function Say(text)
	text = tostring(text)
	if #text > 240 then text = text:sub(1, 237) .. "..." end
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. text)
end

local function Short(text)
	text = tostring(text):gsub("[\r\n]+", " ")
	if #text > LINE_MAX then text = text:sub(1, LINE_MAX - 3) .. "..." end
	return text
end

--------------------------------------------------------------------------------
-- Reading real frames safely
--------------------------------------------------------------------------------

local function Num(v)
	if issecret(v) or type(v) ~= "number" then return nil end
	return v
end

local function Bool(v)
	if issecret(v) then return nil end
	return v and true or false
end

-- obj:method(...) when the object has it, pcall'd; nothing on an error.
local function CallMethod(obj, method, ...)
	if type(obj) ~= "table" then return nil end
	local ok, fn = pcall(function() return obj[method] end)
	if not ok or type(fn) ~= "function" then return nil end
	local okCall, a, b, c, d, e = pcall(fn, obj, ...)
	if okCall then return a, b, c, d, e end
	return nil
end

-- obj:method() as a list of every value it returns (GetChildren, GetRegions: any number of them).
local function List(obj, method)
	if type(obj) ~= "table" then return {} end
	local ok, fn = pcall(function() return obj[method] end)
	if not ok or type(fn) ~= "function" then return {} end
	local out = { pcall(fn, obj) }
	if not out[1] then return {} end
	table.remove(out, 1)
	return out
end

local function IsVisible(region) return Bool(CallMethod(region, "IsVisible")) == true end

-- A region's rectangle in screen units: { l, b, r, t } or nil (not laid out, secret geometry).
local function Rect(region)
	local l, b, w, h = CallMethod(region, "GetScaledRect")
	l, b, w, h = Num(l), Num(b), Num(w), Num(h)
	if not (l and b and w and h) then
		l, b, w, h = CallMethod(region, "GetRect")
		l, b, w, h = Num(l), Num(b), Num(w), Num(h)
		local s = Num(CallMethod(region, "GetEffectiveScale")) or 1
		if not (l and b and w and h) then return nil end
		l, b, w, h = l * s, b * s, w * s, h * s
	end
	return { l = l, b = b, r = l + w, t = b + h }
end
SelfTest.Rect = Rect

local function Intersect(a, b)
	if not (a and b) then return nil end
	local r = { l = math.max(a.l, b.l), b = math.max(a.b, b.b), r = math.min(a.r, b.r), t = math.min(a.t, b.t) }
	if r.r - r.l <= 0 or r.t - r.b <= 0 then return nil end
	return r
end

local function Parent(region)
	local parent = CallMethod(region, "GetParent")
	if type(parent) ~= "table" then return nil end
	return parent
end

-- What the clipping frames above it (SetClipsChildren, scroll frames) leave of a region: the rectangle, or nil and
-- the frame that clipped it all away.
local function ClippedRect(region)
	local rect = Rect(region)
	if not rect then return nil end
	local up = Parent(region)
	for _ = 1, 40 do
		if not up then break end
		local clips = Bool(CallMethod(up, "DoesClipChildren")) or CallMethod(up, "GetObjectType") == "ScrollFrame"
		if clips then
			rect = Intersect(rect, Rect(up))
			if not rect then return nil, up end
		end
		up = Parent(up)
	end
	return rect
end

-- Not hidden and not clipped away entirely (a row scrolled out of its scroll frame is "visible" but not on screen).
function SelfTest.OnScreen(region)
	return IsVisible(region) and ClippedRect(region) ~= nil
end

-- A short name for a frame or region in a report line.
local function Label(region)
	if type(region) ~= "table" then return tostring(region) end
	local name = CallMethod(region, "GetDebugName")
	if type(name) ~= "string" or issecret(name) or name == "" then name = tostring(CallMethod(region, "GetObjectType") or "?") end
	name = name:gsub("^SpookieUI", "")
	if #name > 70 then name = "..." .. name:sub(-67) end
	return name
end
SelfTest.Label = Label

local function EffectiveAlpha(region)
	local alpha = Num(CallMethod(region, "GetEffectiveAlpha"))
	if alpha then return alpha end
	alpha = Num(CallMethod(region, "GetAlpha")) or 1
	if Bool(CallMethod(region, "IsIgnoringParentAlpha")) then return alpha end
	local parent = Parent(region)
	return alpha * (parent and (Num(CallMethod(parent, "GetEffectiveAlpha")) or 1) or 1)
end

local function StrataOf(frame)
	local strata = CallMethod(frame, "GetFrameStrata")
	return STRATA[strata] or 3, strata or "?"
end

local function Key(frame)
	-- A texture has no strata or level of its own: it draws at its frame's (scrap.marks read "?/0" for the junk coin).
	if CallMethod(frame, "GetFrameLevel") == nil then frame = CallMethod(frame, "GetParent") or frame end
	local index, strata = StrataOf(frame)
	local level = Num(CallMethod(frame, "GetFrameLevel")) or 0
	return index * 100000 + level, ("%s/%d"):format(strata, level)
end

local MODEL_TYPES = { PlayerModel = true, Model = true, ModelScene = true, CinematicModel = true, DressUpModel = true, TabardModel = true }

-- Does this region put something on the screen (not a mask, not hover-only light, not near-transparent)?
local function Paints(region)
	local kind = CallMethod(region, "GetObjectType")
	if kind == "MaskTexture" then return false end
	if not IsVisible(region) then return false end
	-- A list's edge fade (DungeonsFinderArt EdgeFade) shades the rows under it on purpose: never a cover.
	local okFade, fade = pcall(function() return region.edgeFade end)
	if okFade and fade == true then return false end
	if kind == "Texture" or kind == "Line" then
		if CallMethod(region, "GetDrawLayer") == "HIGHLIGHT" then return false end
		local blend = CallMethod(region, "GetBlendMode")
		if blend == "ADD" then return false end
	elseif kind == "FontString" then
		local text = CallMethod(region, "GetText")
		if not issecret(text) and (type(text) ~= "string" or text == "") then return false end
	else
		return false
	end
	return EffectiveAlpha(region) >= COVER_ALPHA
end

-- Every visible frame under root (root included), depth first; hidden subtrees skipped.
local function Walk(root, visit, depth)
	depth = depth or 0
	if depth > 30 or not (CallMethod(root, "IsShown")) then return end
	visit(root)
	for _, child in ipairs(List(root, "GetChildren")) do
		if type(child) == "table" then Walk(child, visit, depth + 1) end
	end
end

local function Regions(frame)
	return List(frame, "GetRegions")
end

-- The top window a frame sits in: its last ancestor under UIParent.
local function RootOf(frame)
	local root, up = frame, Parent(frame)
	for _ = 1, 40 do
		if not up or up == UIParent then break end
		root, up = up, Parent(up)
	end
	return root
end

-- The paint (or, for mode "mouse", the click) layer of a window: { owner, region, rect, key, keyText } per painting
-- region / mouse-enabled frame, cached until the test yields (the next Wait).
local cache = setmetatable({}, { __mode = "k" })
local generation = 0

local function Layer(root, mode)
	mode = mode or "paint"
	local slot = cache[root]
	if not (slot and slot.gen == generation) then
		slot = { gen = generation }
		cache[root] = slot
	end
	if slot[mode] then return slot[mode] end
	local list = {}
	Walk(root, function(frame)
		local key, keyText = Key(frame)
		if mode == "mouse" then
			if Bool(CallMethod(frame, "IsMouseEnabled")) and EffectiveAlpha(frame) > 0.05 then
				local rect = ClippedRect(frame)
				if rect then list[#list + 1] = { owner = frame, region = frame, rect = rect, key = key, keyText = keyText } end
			end
			return
		end
		if MODEL_TYPES[CallMethod(frame, "GetObjectType") or ""] and EffectiveAlpha(frame) >= COVER_ALPHA then
			local rect = ClippedRect(frame)
			if rect then list[#list + 1] = { owner = frame, region = frame, rect = rect, key = key, keyText = keyText } end
		end
		for _, region in ipairs(Regions(frame)) do
			if type(region) == "table" and Paints(region) then
				local rect = ClippedRect(region)
				if rect then list[#list + 1] = { owner = frame, region = region, rect = rect, key = key, keyText = keyText } end
			end
		end
	end)
	slot[mode] = list
	return list
end

local function Within(frame, ancestor)
	local up = frame
	for _ = 1, 40 do
		if not up then return false end
		if up == ancestor then return true end
		up = Parent(up)
	end
	return false
end

local function Covers(rect, x, y) return x >= rect.l and x <= rect.r and y >= rect.b and y <= rect.t end

local function RegionText(region)
	local kind = CallMethod(region, "GetObjectType") or "?"
	if kind == "Texture" then
		local atlas = CallMethod(region, "GetAtlas")
		if type(atlas) == "string" and atlas ~= "" then return "Texture atlas " .. atlas end
		local file = CallMethod(region, "GetTexture")
		if file ~= nil and not issecret(file) then return "Texture " .. tostring(file):match("[^\\/]*$") end
		return "Texture"
	end
	return kind
end

-- What is drawn over frame at (x, y): the frontmost entry of the window's layer that is not the frame's own content
-- and sorts above the frame's own frontmost content there. Returns that entry and the frame's key text, or nil.
local function CoverAt(frame, root, x, y, mode)
	local layer = Layer(root, mode)
	local mineKey, mineText = Key(frame)
	if mode ~= "mouse" then
		for _, e in ipairs(layer) do
			if e.key > mineKey and Covers(e.rect, x, y) and Within(e.owner, frame) then mineKey, mineText = e.key, e.keyText end
		end
	end
	-- The frontmost; at the same strata and level a frame that is not one of the target's ancestors wins (the sibling
	-- painting rather than the window's own background), then the one drawn later in the walk (deeper).
	-- A window's own border (its NineSlice) paints only its rim: its edge pieces' rectangles reach far in, see-through
	-- (the combined bags' metal left edge, 75 wide from 13 outside, over the first slot's junk coin, 2026-10-20 run).
	local rootRect = root and root.NineSlice and Rect(root)
	local best, bestOuter
	for _, e in ipairs(layer) do
		local rim = not rootRect or e.owner ~= root.NineSlice
			or x < rootRect.l + 8 or x > rootRect.r - 8 or y < rootRect.b + 8 or y > rootRect.t - 8
		if rim and e.key > mineKey and Covers(e.rect, x, y) and not Within(e.owner, frame) then
			local outer = not Within(frame, e.owner)
			if not best or e.key > best.key or (e.key == best.key and (outer or not bestOuter)) then best, bestOuter = e, outer end
		end
	end
	return best, mineText
end

--------------------------------------------------------------------------------
-- The toast and the copy window
--------------------------------------------------------------------------------

local toast

local function Toast(text)
	if not toast then
		local Style = ns.Style
		toast = CreateFrame("Frame", nil, UIParent)
		toast:SetFrameStrata("FULLSCREEN_DIALOG")
		toast:SetPoint("TOP", UIParent, "TOP", 0, -96)
		toast:SetSize(240, 26)
		toast:EnableMouse(false)
		if Style then
			Style.Solid(toast, "BACKGROUND", "panel"):SetAllPoints()
			Style.Border(toast, "lineHi")
			toast.text = Style.Text(toast, 12, "text")
		else
			toast.text = toast:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		end
		toast.text:SetPoint("CENTER")
		toast:Hide()
	end
	if not text then
		toast:Hide()
		return
	end
	toast.text:SetText(text)
	toast:SetWidth(math.max(160, math.ceil(Num(toast.text:GetStringWidth()) or 200) + 28))
	toast:Show()
end
SelfTest.Toast = function() return toast end -- docs/harness/selftest.lua

--------------------------------------------------------------------------------
-- Windows the player opens (T:NeedWindow and the guided pass)
--------------------------------------------------------------------------------

-- The self-test never opens a Blizzard window (rulebook "Blizzard windows: opened by the player"). A test that needs
-- one calls T:NeedWindow(key): shown, the test goes on; not shown, it skips with the window's reason and records
-- needs = key. After the pass, the guided pass asks for each needed window in turn (order: NPC windows last) and runs
-- the tests waiting for it again once the player has opened it. Each shown() is the condition its tests checked
-- before NeedWindow; label is the prompt's line, reason the skip's (both a string or a function giving one).
local function Showing(name, method)
	local frame = _G[name]
	return type(frame) == "table" and Bool(CallMethod(frame, method or "IsShown")) == true
end

-- " (I)": the key bound to a binding (as the client names it); "" when none is bound.
local function KeyHint(binding)
	local key = GetBindingKey and GetBindingKey(binding)
	if issecret(key) or type(key) ~= "string" or key == "" then return "" end
	local text = GetBindingText and GetBindingText(key)
	return (" (%s)"):format((not issecret(text) and type(text) == "string" and text ~= "") and text or key)
end

local function OpenHint(which)
	local W = ns.Widgets
	return W and W.OpenHint and W.OpenHint(which) or "from the menu bar"
end

-- The world map is open on a zone (not a continent or the world): what the map tests read their pins from.
local function MapOnZone()
	if not Showing("WorldMapFrame") then return false end
	local mapID = Num(CallMethod(WorldMapFrame, "GetMapID"))
	local info = mapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	local zone = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
	return type(info) == "table" and not issecret(info.mapType) and info.mapType == zone
end

local WINDOWS = {
	groupfinder = { order = 1, label = function() return "Open the Group Finder" .. KeyHint("TOGGLEGROUPFINDER") end,
		reason = function() return "open the Looking For Group window first (" .. OpenHint("groupfinder") .. ")" end,
		shown = function() return Showing("LFGParentFrame") end },
	spellbook = { order = 2, label = function() return "Open the spellbook" .. KeyHint("TOGGLESPELLBOOK") end,
		reason = function() return "open the spellbook first (" .. OpenHint("spellbook") .. ")" end,
		shown = function() return Showing("PlayerSpellsFrame") end },
	character = { order = 3, label = function() return "Open the Character frame" .. KeyHint("TOGGLECHARACTER0") .. " on its paper doll" end,
		reason = "open the Character frame (C) on its paper doll, then run this test",
		shown = function() return Showing("PaperDollFrame", "IsVisible") end },
	bags = { order = 4, label = function() return "Open your bags" .. KeyHint("OPENALLBAGS") end,
		reason = "open your bags first (B), then run this test again",
		shown = function()
			local B = ns.BagMarks
			for _, frame in ipairs(B and B.ContainerFrames and B.ContainerFrames() or {}) do
				if Bool(CallMethod(frame, "IsShown")) then return true end
			end
			return type(IsBagOpen) == "function" and IsBagOpen(0) == true
		end },
	-- Macro check stands aside while another window is right of the macro window (2026-10-20 run: the Character frame
	-- and the Group Finder of the earlier steps were still open, so check.dock / check.lint found it hidden).
	macro = { order = 5, label = "Close the other windows, then open the macro window (/macro)",
		reason = "open the macro window (/macro), then run this test again",
		shown = function()
			local MC = ns.MacroCheck
			return Showing("MacroFrame") and not (MC and MC.Occupied and MC.Occupied())
		end },
	profession = { order = 6, label = "Open a profession's window",
		reason = "open a profession first (its window); nothing is opened from code",
		shown = function() return Showing("ProfessionsFrame") end },
	worldmap = { order = 7, label = function() return "Open the world map" .. KeyHint("TOGGLEWORLDMAP") .. " on a zone" end,
		reason = function() return Showing("WorldMapFrame") and "open the world map on a zone (not a continent)" or "open the world map on a zone first" end,
		shown = MapOnZone },
	-- An NPC's window: the player walks to one, so these come last.
	trainer = { order = 8, label = "Talk to a profession trainer (their training window)",
		reason = "open a profession trainer's window first",
		-- Blizzard's window up too: IsTradeskillTrainer may still answer for the last trainer once it closed.
		shown = function()
			return Showing("ClassTrainerFrame") and IsTradeskillTrainer ~= nil and Bool(IsTradeskillTrainer()) == true
		end },
	auction = { order = 9, label = "Talk to an auctioneer (the Auction House)",
		reason = "AH not open",
		shown = function() return Showing("AuctionHouseFrame") end },
	-- 0.97.0: the restock drawer hangs on the vendor's window (Modules/QoL/RestockDrawer.lua).
	merchant = { order = 10, label = "Talk to a vendor (their Merchant window)",
		reason = "open a vendor's window first; nothing is bought by the test",
		shown = function() return Showing("MerchantFrame") end },
	-- 0.99.344: the recipient arrow sits on the Send Mail tab (Modules/QoL/Mail.lua; Tests/CoverSocial.lua mail.arrow)
	mailbox = { order = 11, label = "Open a mailbox and its Send Mail tab",
		reason = "open a mailbox's Send Mail tab first; nothing is sent by the test",
		shown = function() return Showing("SendMailFrame") end },
}
SelfTest.WINDOWS = WINDOWS -- docs/harness/selftest.lua adds a window of its own

local function Value(v)
	if type(v) == "function" then return v() end
	return v
end

-- The guided pass's prompt, where the toast sits (top centre: the middle of the screen stays free for the windows):
-- a flat panel with what to open, how many tests wait for it, and Skip these / Stop. One at a time; hidden while the
-- tests run. Prompt(nil) hides it; active: the window is open (the status line in the accent colour).
local prompt
local Guided = {} -- the guided pass's steps (The run, below)

local function Prompt(label, status, active)
	if not label then
		if prompt then prompt:Hide() end
		return
	end
	local Style, Widgets = ns.Style, ns.Widgets
	if not prompt then
		prompt = CreateFrame("Frame", nil, UIParent)
		prompt:SetFrameStrata("FULLSCREEN_DIALOG")
		prompt:SetPoint("TOP", UIParent, "TOP", 0, -96)
		prompt:SetHeight(52)
		prompt:EnableMouse(true)
		local function Make(text, fn)
			local onClick = function() Guard(fn)() end
			if Widgets and Widgets.Button then return Widgets.Button(prompt, text, onClick) end
			local button = CreateFrame("Button", nil, prompt, "UIPanelButtonTemplate")
			button:SetSize(90, 24)
			button:SetText(text)
			button:SetScript("OnClick", onClick)
			return button
		end
		if Style then
			Style.Solid(prompt, "BACKGROUND", "panel"):SetAllPoints()
			Style.Border(prompt, "lineHi")
			prompt.label = Style.Text(prompt, 13, "text")
			prompt.status = Style.Text(prompt, 11, "muted")
		else
			prompt.label = prompt:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
			prompt.status = prompt:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		end
		prompt.label:SetPoint("TOPLEFT", 14, -10)
		prompt.status:SetPoint("TOPLEFT", prompt.label, "BOTTOMLEFT", 0, -5)
		prompt.stop = Make("Stop", function() Guided.Stop() end)
		prompt.skip = Make("Skip these", function() Guided.Skip() end)
		prompt.stop:SetPoint("RIGHT", -12, 0)
		prompt.skip:SetPoint("RIGHT", prompt.stop, "LEFT", -6, 0)
	end
	prompt.label:SetText(label)
	prompt.status:SetText(status or "")
	if Style then prompt.status:SetTextColor(Style.Color(active and "accent" or "muted")) end
	local text = math.max(Num(prompt.label:GetStringWidth()) or 200, Num(prompt.status:GetStringWidth()) or 200)
	local buttons = (Num(prompt.skip:GetWidth()) or 90) + 6 + (Num(prompt.stop:GetWidth()) or 60)
	prompt:SetWidth(math.max(380, math.ceil(14 + text + 24 + buttons + 12)))
	prompt:Show()
end
SelfTest.Prompt = function() return prompt end -- docs/harness/selftest.lua

--------------------------------------------------------------------------------
-- T: what a test gets
--------------------------------------------------------------------------------

local TMeta = {}
TMeta.__index = TMeta

local function Check(T, ok, message)
	T.result.checks = T.result.checks + 1
	if not ok then
		T.result.failed = T.result.failed + 1
		T.result.failures[#T.result.failures + 1] = Short(message)
	end
	return ok and true or false
end

function TMeta:Expect(cond, message)
	return Check(self, cond and true or false, message or "expectation failed")
end

-- Pauses the test; the run goes on after this many seconds (a C_Timer). Layout and motion settle meanwhile.
function TMeta:Wait(seconds)
	coroutine.yield("wait", tonumber(seconds) or 0)
end

function TMeta:Skip(reason)
	self.result.skipReason = Short(reason or "skipped")
	error(SKIP, 0)
end

-- A Blizzard window the test needs open (WINDOWS above): shown, the test goes on (true); not shown, it skips with the
-- window's reason (or the one given) and records the window on its result (needs) for the guided pass.
function TMeta:NeedWindow(key, reason)
	local window = WINDOWS[key]
	if not window then error("NeedWindow: no window '" .. tostring(key) .. "'", 2) end
	if window.shown() then return true end
	self.result.needs = key
	self:Skip(reason or Value(window.reason))
end

function TMeta:Note(text)
	self.result.notes[#self.result.notes + 1] = Short(text)
end

-- fn runs when the test ends (last registered first), also when it failed, errored or combat stopped the run.
function TMeta:Restore(fn)
	self.touched = true
	self.restores[#self.restores + 1] = fn
end

local Copy = ns.Copy

-- tbl[key] as it is now comes back when the test ends (tables deep-copied).
function TMeta:SaveValue(tbl, key)
	if type(tbl) ~= "table" then return end
	local saved = Copy(tbl[key])
	self:Restore(function() tbl[key] = saved end)
end

-- A module option set for the test (ns.SetOption: the module refreshes) and set back after it.
function TMeta:SetOption(id, key, value)
	local db = ns.GetDB and ns.GetDB(id)
	if not db then return false end
	local saved = Copy(db[key])
	self:Restore(function() ns.SetOption(id, key, saved) end)
	ns.SetOption(id, key, value)
	return true
end

-- target: a function (called guarded; its results returned) or a frame (shown; hidden again after the test when it
-- was hidden before).
function TMeta:Open(target, name)
	generation = generation + 1
	self.touched = true
	if type(target) == "function" then
		local results = { pcall(target) }
		if not results[1] then
			Check(self, false, ("open %s: %s"):format(name or "", tostring(results[2])))
			return nil
		end
		return unpack(results, 2)
	end
	if type(target) == "table" and target.Show then
		local was = Bool(CallMethod(target, "IsShown"))
		CallMethod(target, "Show")
		self:Restore(function() if not was then CallMethod(target, "Hide") end end)
		return target
	end
	Check(self, false, "open " .. tostring(name or target) .. ": nothing to open")
	return nil
end

-- A button's click, as the player's (Button:Click, else its OnClick script).
function TMeta:Click(button, mouseButton)
	generation = generation + 1
	self.touched = true
	if type(button) ~= "table" then return Check(self, false, "click: no button") end
	if CallMethod(button, "GetObjectType") and type(button.Click) == "function" then
		local ok, err = pcall(button.Click, button, mouseButton or "LeftButton")
		if not ok then return Check(self, false, "click " .. Label(button) .. ": " .. tostring(err)) end
		return true
	end
	local script = CallMethod(button, "GetScript", "OnClick")
	if type(script) ~= "function" then return Check(self, false, "click " .. Label(button) .. ": no OnClick") end
	local ok, err = pcall(script, button, mouseButton or "LeftButton", false)
	if not ok then return Check(self, false, "click " .. Label(button) .. ": " .. tostring(err)) end
	return true
end

-- One screenshot per label: the toast and the tooltip hide, the layout settles (0.4 s), Screenshot(), the client's
-- answer (SCREENSHOT_SUCCEEDED / FAILED) is awaited. The chat report names it "#n label" in the order taken.
function TMeta:Shot(label)
	label = tostring(label or self.def.id)
	if run.shotLabels[label] then
		self:Note("second screenshot '" .. label .. "' not taken (one per label)")
		return nil
	end
	run.shotLabels[label] = true
	Toast(nil)
	if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
	self:Wait(SHOT_SETTLE)
	if InCombatLockdown() then return nil end
	run.shotPending = true
	run.shotOK = nil
	local ok, err = pcall(Screenshot)
	if not ok then
		run.shotPending = false
		Check(self, false, "screenshot '" .. label .. "': " .. tostring(err))
		Toast(run.toastText)
		return nil -- no file: not numbered, so the numbers still match the files in order
	else
		local waited = 0
		while run.shotPending and waited < SHOT_TIMEOUT do
			self:Wait(0.1)
			waited = waited + 0.1
		end
		if run.shotPending then
			run.shotPending = false
			self:Note("screenshot '" .. label .. "': no answer from the client (taken? check the Screenshots folder)")
		elseif run.shotOK == false then
			Check(self, false, "screenshot '" .. label .. "': the client says it failed")
			Toast(run.toastText)
			return nil
		end
	end
	run.shots = run.shots + 1
	local n = run.shots
	self.result.shots[#self.result.shots + 1] = { n = n, label = label }
	Toast(run.toastText)
	return n
end

-- Visible: shown with every parent, effective alpha over 0.05, a size, not clipped away, on the screen.
function TMeta:Visible(frame, name)
	name = name or Label(frame)
	if type(frame) ~= "table" then return Check(self, false, name .. ": missing") end
	if not IsVisible(frame) then return Check(self, false, name .. ": not visible (hidden or a parent hidden)") end
	local alpha = EffectiveAlpha(frame)
	if alpha <= 0.05 then return Check(self, false, ("%s: transparent (alpha %.2f)"):format(name, alpha)) end
	local rect = Rect(frame)
	if not rect then return Check(self, false, name .. ": no size or position (not laid out)") end
	if rect.r - rect.l < 0.5 or rect.t - rect.b < 0.5 then
		return Check(self, false, ("%s: zero size (%.1f x %.1f)"):format(name, rect.r - rect.l, rect.t - rect.b))
	end
	local clipped, by = ClippedRect(frame)
	if not clipped then return Check(self, false, name .. ": clipped away by " .. Label(by)) end
	local screen = Rect(UIParent)
	if screen and (rect.l < screen.l - 1 or rect.b < screen.b - 1 or rect.r > screen.r + 1 or rect.t > screen.t + 1) then
		return Check(self, false, ("%s: partly off screen (%.0f,%.0f to %.0f,%.0f)"):format(name, rect.l, rect.b, rect.r, rect.t))
	end
	return Check(self, true)
end

local function Points(rect, which)
	local cx, cy = (rect.l + rect.r) / 2, (rect.b + rect.t) / 2
	if which == "centre" then return { { cx, cy } } end
	local w, h = rect.r - rect.l, rect.t - rect.b
	return { { cx, cy }, { rect.l + w * 0.25, rect.b + h * 0.25 }, { rect.l + w * 0.75, rect.b + h * 0.25 },
		{ rect.l + w * 0.25, rect.b + h * 0.75 }, { rect.l + w * 0.75, rect.b + h * 0.75 } }
end

-- OnTop: nothing of the same window (opts.root, else the frame's top window) is drawn over the frame at its centre
-- and four inner points (opts.points = "centre" for the centre only). "Over" = in a higher strata, or the same strata
-- and a higher frame level, than the frame's own frontmost content at that point; only painting regions count (not
-- masks, not HIGHLIGHT, not ADD light, alpha >= 0.5), each clipped by its clipping ancestors. A texture-bearing
-- ancestor sibling (an inset's painting at a higher level) is reported by name.
function TMeta:OnTop(frame, name, opts)
	opts = opts or {}
	name = name or Label(frame)
	if type(frame) ~= "table" or not IsVisible(frame) then return Check(self, false, name .. ": not visible, cannot check what covers it") end
	local rect = ClippedRect(frame)
	if not rect then return Check(self, false, name .. ": no rectangle on screen") end
	local root = opts.root or RootOf(frame)
	local points = Points(rect, opts.points)
	local hits, first, mine = 0, nil, nil
	for _, p in ipairs(points) do
		local cover, mineText = CoverAt(frame, root, p[1], p[2], opts.mode)
		if cover then
			hits = hits + 1
			if not first then first, mine = cover, mineText end
		end
	end
	if hits == 0 then return Check(self, true) end
	return Check(self, false, ("%s (%s) is covered by %s [%s] (%s) at %d of %d points"):format(name, mine,
		Label(first.region ~= first.owner and first.region or first.owner),
		RegionText(first.region), first.keyText, hits, #points))
end

-- Inside: the child's rectangle lies in the parent's (0.5 screen units of slack).
function TMeta:Inside(child, parent, name)
	name = name or (Label(child) .. " in " .. Label(parent))
	local a, b = Rect(child), Rect(parent)
	if not (a and b) then return Check(self, false, name .. ": no rectangle") end
	local out = math.max(b.l - a.l, a.r - b.r, b.b - a.b, a.t - b.t)
	if out > 0.5 then
		return Check(self, false, ("%s: sticks out by %.1f (child %.0f,%.0f-%.0f,%.0f; parent %.0f,%.0f-%.0f,%.0f)"):format(name, out,
			a.l, a.b, a.r, a.t, b.l, b.b, b.r, b.t))
	end
	return Check(self, true)
end

-- NoOverlap: no two of the visible frames in the list share more than 0.5 x 0.5 screen units (rows, medallions,
-- chips side by side). opts.clipped: each frame as its clipping frames leave it (a medallion half scrolled out of
-- its strip is measured by its visible part; one clipped away entirely is left out).
function TMeta:NoOverlap(list, name, opts)
	name = name or "elements"
	local shown = {}
	for index, frame in ipairs(list or {}) do
		if IsVisible(frame) then
			local rect
			if opts and opts.clipped then rect = ClippedRect(frame) else rect = Rect(frame) end
			if rect then shown[#shown + 1] = { index = index, frame = frame, rect = rect } end
		end
	end
	local bad = {}
	for i = 1, #shown do
		for j = i + 1, #shown do
			local hit = Intersect(shown[i].rect, shown[j].rect)
			if hit and hit.r - hit.l > 0.5 and hit.t - hit.b > 0.5 then
				bad[#bad + 1] = ("#%d/#%d by %.0fx%.0f"):format(shown[i].index, shown[j].index, hit.r - hit.l, hit.t - hit.b)
			end
		end
	end
	if #bad == 0 then return Check(self, true) end
	return Check(self, false, ("%s: %d overlap(s) of %d shown: %s"):format(name, #bad, #shown, table.concat(bad, ", ", 1, math.min(#bad, 6))))
end

local function TextOf(fs)
	local text = CallMethod(fs, "GetText")
	if issecret(text) then return "<secret>", true end
	if type(text) ~= "string" then return "" end
	return text
end

-- Why a font string does not fit, or nil: no font, empty (unless allowEmpty), cut short.
local function TextProblem(fs, allowEmpty)
	local font = CallMethod(fs, "GetFont")
	if font == nil then return "font not loaded (GetFont nil)" end
	local text, secret = TextOf(fs)
	if text == "" then return (not allowEmpty) and "empty text" or nil end
	if secret then return nil end
	local truncated = CallMethod(fs, "IsTruncated")
	if issecret(truncated) then return nil end
	-- fs.cutWithTip: cut on purpose ("..." with the whole text in its tooltip, docs/DESIGN.md "Columns in a list row").
	local okCut, cutWithTip = pcall(function() return fs.cutWithTip end)
	if truncated ~= nil then
		if truncated and okCut and cutWithTip == true then return nil end
		if truncated then
			return ("cut short: '%s' (%.0f wide, needs %.0f)"):format(text:sub(1, 50), Num(CallMethod(fs, "GetWidth")) or -1,
				Num(CallMethod(fs, "GetUnboundedStringWidth")) or -1)
		end
		return nil
	end
	local lines = Num(CallMethod(fs, "GetNumLines")) or 1
	local width, need = Num(CallMethod(fs, "GetWidth")), Num(CallMethod(fs, "GetUnboundedStringWidth")) or Num(CallMethod(fs, "GetStringWidth"))
	if lines <= 1 and width and need and need > width + 0.5 and not (okCut and cutWithTip == true) then
		return ("too wide: '%s' (%.0f wide, needs %.0f)"):format(text:sub(1, 50), width, need)
	end
	return nil
end

-- TextFits: a font string shows its whole text (IsTruncated; the width when the client lacks it), has a loaded font,
-- and is not empty unless opts.allowEmpty.
function TMeta:TextFits(fs, name, opts)
	opts = opts or {}
	name = name or Label(fs)
	if type(fs) ~= "table" then return Check(self, false, name .. ": missing") end
	if not IsVisible(fs) and not opts.hidden then return Check(self, false, name .. ": not visible") end
	local problem = TextProblem(fs, opts.allowEmpty)
	if problem then return Check(self, false, name .. ": " .. problem) end
	return Check(self, true)
end

-- TextsFit: every visible, non-empty font string under root is not cut short (one check; the first few named).
function TMeta:TextsFit(root, name)
	name = name or Label(root)
	if type(root) ~= "table" or not IsVisible(root) then return Check(self, false, name .. ": not visible") end
	local bad, count = {}, 0
	Walk(root, function(frame)
		for _, region in ipairs(Regions(frame)) do
			if type(region) == "table" and CallMethod(region, "GetObjectType") == "FontString" and IsVisible(region) and EffectiveAlpha(region) > 0.05 then
				count = count + 1
				local problem = TextProblem(region, true)
				if problem then bad[#bad + 1] = problem end
			end
		end
	end)
	if #bad == 0 then return Check(self, true) end
	return Check(self, false, ("%s: %d of %d texts: %s"):format(name, #bad, count, table.concat(bad, "; ", 1, math.min(#bad, 3))))
end

function TMeta:Atlas(atlasName)
	local info = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlasName)
	return Check(self, info ~= nil, "atlas " .. tostring(atlasName) .. ": not on this client")
end

function TMeta:TextureLoaded(texture, name)
	name = name or Label(texture)
	if type(texture) ~= "table" then return Check(self, false, name .. ": missing") end
	local atlas, file, id = CallMethod(texture, "GetAtlas"), CallMethod(texture, "GetTexture"), CallMethod(texture, "GetTextureFileID")
	local loaded = (atlas ~= nil and atlas ~= "") or file ~= nil or (id ~= nil and id ~= 0)
	return Check(self, loaded, name .. ": no texture or atlas set (file missing on this client?)")
end

-- Clickable: visible, takes the mouse, and no mouse-enabled frame of the window lies over its centre.
function TMeta:Clickable(button, name)
	name = name or Label(button)
	if type(button) ~= "table" or not IsVisible(button) then return Check(self, false, name .. ": not visible") end
	if not Bool(CallMethod(button, "IsMouseEnabled")) then return Check(self, false, name .. ": does not take the mouse") end
	local rect = ClippedRect(button)
	if not rect then return Check(self, false, name .. ": clipped away") end
	local cover, mine = CoverAt(button, RootOf(button), (rect.l + rect.r) / 2, (rect.b + rect.t) / 2, "mouse")
	if cover then
		return Check(self, false, ("%s (%s): clicks go to %s (%s)"):format(name, mine, Label(cover.owner), cover.keyText))
	end
	return Check(self, true)
end

-- NotProtected: neither the frame nor anything under it is protected (a protected window cannot open or close in
-- combat: the options window's ADDON_ACTION_BLOCKED of 2026-10-05).
function TMeta:NotProtected(frame, name)
	name = name or Label(frame)
	if type(frame) ~= "table" then return Check(self, false, name .. ": missing") end
	local found = {}
	local function Look(f, depth)
		if depth > 20 or #found >= 4 then return end
		local protected, explicit = CallMethod(f, "IsProtected")
		if Bool(protected) or Bool(explicit) then found[#found + 1] = Label(f) .. (Bool(explicit) and " (secure)" or "") end
		for _, child in ipairs(List(f, "GetChildren")) do
			if type(child) == "table" then Look(child, depth + 1) end
		end
	end
	Look(frame, 0)
	if #found == 0 then return Check(self, true) end
	return Check(self, false, name .. ": protected - " .. table.concat(found, ", "))
end

-- The visible frames of a list or a keyed table, in list order (keyed ones by their top, top first).
function TMeta:Shown(list)
	local out = {}
	if type(list) ~= "table" then return out end
	if #list > 0 then
		for _, frame in ipairs(list) do if IsVisible(frame) then out[#out + 1] = frame end end
		return out
	end
	for _, frame in pairs(list) do if type(frame) == "table" and IsVisible(frame) then out[#out + 1] = frame end end
	table.sort(out, function(a, b)
		local ra, rb = Rect(a), Rect(b)
		return (ra and ra.t or 0) > (rb and rb.t or 0)
	end)
	return out
end

--------------------------------------------------------------------------------
-- Registry
--------------------------------------------------------------------------------

-- The test files live in their own load-on-demand addon, SpookieUI_Tests (audit #13, 2026-10-12): nobody pays for
-- them at login, in memory or time. The first use of the self-test - SelfTest.Tests, Select, Remove or Command - loads
-- it with C_AddOns.LoadAddOn, handing it this namespace in the global SpookieUI_TestsNS for the length of that one call
-- (its Bridge.lua points its own namespace at ours). Each Tests/*.lua hands its body to SelfTest.Defer as it loads;
-- the bodies then run, and their tests register, in its toc order. A client without the folder (or with it turned off)
-- gets one chat line saying where it is and an empty test list. The harness loads it through docs/harness/lodstub.lua.
local TESTS_ADDON = "SpookieUI_Tests"
local loaders, loaded = {}, false

function SelfTest.Defer(fn)
	if loaded then
		local ok, err = pcall(fn)
		if not ok then ns.Print("self-test: a test file failed to load: " .. tostring(err)) end
		return
	end
	loaders[#loaders + 1] = fn
end

local REASONS = {
	MISSING = "it is not in the AddOns folder (clone it next to SpookieUI, then /reload)",
	DISABLED = "it is turned off in the AddOn list",
	NO_API = "this client cannot load addons on demand",
}

-- Loads the tests once per session; true when they are there. Never in combat (LoadAddOn runs the files at once); a
-- missing folder is tried again on the next use, as nothing else is loaded meanwhile.
function SelfTest.Load()
	if loaded then return true end
	if InCombatLockdown() then return false end
	local api = C_AddOns
	if not (api and api.IsAddOnLoaded and api.IsAddOnLoaded(TESTS_ADDON)) then
		local ok, done, reason = false, false, "NO_API"
		if api and api.LoadAddOn then
			SpookieUI_TestsNS = ns
			ok, done, reason = pcall(api.LoadAddOn, TESTS_ADDON)
			SpookieUI_TestsNS = nil
		end
		if not (ok and done) then
			reason = ok and tostring(reason or "NOT_LOADED") or ("error: " .. tostring(done))
			ns.Print(("/spookie selftest needs the %s folder (github.com/Spookiexd/%s) - %s"):format(TESTS_ADDON, TESTS_ADDON,
				REASONS[reason] or reason))
			return false
		end
	end
	loaded = true
	local list = loaders
	loaders = nil
	for _, fn in ipairs(list) do
		local ok, err = pcall(fn)
		if not ok then ns.Print("self-test: a test file failed to load: " .. tostring(err)) end
	end
	return true
end

-- The test files waiting for their body to run (0 at login: they are not loaded yet; the harness reads it).
function SelfTest.Pending() return loaders and #loaders or 0 end

-- def: id (unique), group, title, wave (optional number), run(T).
function SelfTest.Add(def)
	if type(def) ~= "table" or type(def.id) ~= "string" or type(def.run) ~= "function" then
		error("SelfTest.Add: def needs an id and a run function", 2)
	end
	if byId[def.id] then
		for i, old in ipairs(tests) do if old == byId[def.id] then table.remove(tests, i) break end end
	end
	def.group = def.group or "Other"
	def.title = def.title or def.id
	def.order = #tests + 1
	tests[#tests + 1] = def
	byId[def.id] = def
	return def
end

function SelfTest.Remove(id)
	if not SelfTest.Load() then return end
	local def = byId[id]
	if not def then return end
	byId[id] = nil
	for i, old in ipairs(tests) do if old == def then table.remove(tests, i) break end end
end

-- Every registered test; empty while the tests cannot load (SelfTest.Load).
function SelfTest.Tests()
	if not SelfTest.Load() then return {} end
	return tests
end

-- The tests a command word picks: "all" / "" every one; a group; an id; an id's first part ("lfg" -> lfg.*);
-- "wave N". Empty while the tests cannot load.
function SelfTest.Select(arg)
	if not SelfTest.Load() then return {} end
	arg =(arg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	local wave = tonumber(arg:match("^wave%s*(%d+)$"))
	local out = {}
	for _, def in ipairs(tests) do
		local id, group = def.id:lower(), def.group:lower()
		local take
		if arg == "" or arg == "all" then take = true
		elseif wave then take = def.wave == wave
		else take = id == arg or group == arg or id:match("^([^%.]+)") == arg or id:sub(1, #arg + 1) == arg .. "." end
		if take then out[#out + 1] = def end
	end
	table.sort(out, function(a, b)
		local wa, wb = a.wave or 0, b.wave or 0
		if wa ~= wb then return wa < wb end
		return a.order < b.order
	end)
	return out
end

--------------------------------------------------------------------------------
-- The run
--------------------------------------------------------------------------------

local events = CreateFrame("Frame")

local function RunRestores(T)
	for i = #T.restores, 1, -1 do
		local ok, err = pcall(T.restores[i])
		if not ok then
			T.result.failed = T.result.failed + 1
			T.result.failures[#T.result.failures + 1] = Short("restore: " .. tostring(err))
		end
	end
	T.restores = {}
	if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
end

local function ShotRange(result)
	local shots = result.shots
	if #shots == 0 then return "" end
	if #shots == 1 then return (" [#%d]"):format(shots[1].n) end
	return (" [#%d-#%d]"):format(shots[1].n, shots[#shots].n)
end

local function ReportTest(result)
	local status = result.status
	local color = status == "PASS" and "|cff59d97b" or status == "SKIP" and "|cffaaaaaa" or "|cffff5c5c"
	if status == "SKIP" then
		Say(("%s %sSKIP|r - %s"):format(result.id, color, result.skipReason or ""))
		return
	end
	Say(("%s %s%s|r (%d checks, %d failed)%s"):format(result.id, color, status, result.checks, result.failed, ShotRange(result)))
	if result.error then DEFAULT_CHAT_FRAME:AddMessage("   - error: " .. Short(result.error)) end
	for i, failure in ipairs(result.failures) do
		if i > CHAT_FAILS then
			DEFAULT_CHAT_FRAME:AddMessage(("   - ... %d more (/spookie selftest report)"):format(#result.failures - CHAT_FAILS))
			break
		end
		DEFAULT_CHAT_FRAME:AddMessage("   - " .. failure)
	end
end

local Step -- below

-- fn after this many seconds, unless the run ended or moved on meanwhile (run.token: Abort, Skip these).
local function Later(seconds, fn)
	local token = run and run.token
	C_Timer.After(math.max(0, seconds or 0), function()
		if run and run.token == token and not run.done then Guard(fn)() end
	end)
end

local function Schedule(seconds) Later(seconds, Step) end

-- What a pass's screenshots and notes said, as one line ("shots: #3 bags, #4 bank; note: ..."), or nil.
local function PassExtra(r)
	local parts, shots = {}, {}
	for _, s in ipairs(r.shots or {}) do shots[#shots + 1] = ("#%d %s"):format(s.n, s.label) end
	if #shots > 0 then parts[#parts + 1] = "shots: " .. table.concat(shots, ", ") end
	for _, n in ipairs(r.notes or {}) do parts[#parts + 1] = "note: " .. n end
	return #parts > 0 and table.concat(parts, "; ") or nil
end

-- Kept compact (audit #15): failures, errors, skips and aborts in full; a pass as its id alone (passIds, in run
-- order), its screenshots and notes as one line (passExtra[id]). The full results stay in memory (SelfTest.LastRun).
local function Save()
	if type(SpookieUIDB) ~= "table" then return end
	local _, build = GetBuildInfo()
	local results, passIds, passExtra = {}, {}, nil
	for _, r in ipairs(run.results) do
		if r.status == "PASS" and not r.error and (r.failed or 0) == 0 then
			passIds[#passIds + 1] = r.id
			local extra = PassExtra(r)
			if extra then
				passExtra = passExtra or {}
				passExtra[r.id] = extra
			end
		else
			results[#results + 1] = r
		end
	end
	-- A run of some tests (a filter) on the same version and build adds to the saved report instead of replacing it:
	-- the tests it ran take their new result, every other test keeps its own, so the last few skips can be run one at a
	-- time (in a dungeon, with a junk item) and one upload holds them all. merged lists the filters added since.
	local prev = SpookieUIDB.selfTest
	local merged
	if run.filter and run.filter ~= "" and run.filter ~= "all" and type(prev) == "table" and prev.version == ns.VERSION
		and prev.build == build and type(prev.results) == "table" and type(prev.passIds) == "table" then
		local ran = {}
		for _, r in ipairs(run.results) do ran[r.id] = true end
		local keptResults, keptPass = {}, {}
		for _, r in ipairs(prev.results) do if type(r) == "table" and not ran[r.id] then keptResults[#keptResults + 1] = r end end
		for _, id in ipairs(prev.passIds) do if not ran[id] then keptPass[#keptPass + 1] = id end end
		for _, r in ipairs(results) do keptResults[#keptResults + 1] = r end
		for _, id in ipairs(passIds) do keptPass[#keptPass + 1] = id end
		if type(prev.passExtra) == "table" then
			for id, extra in pairs(prev.passExtra) do
				if not ran[id] then
					passExtra = passExtra or {}
					passExtra[id] = passExtra[id] or extra
				end
			end
		end
		results, passIds = keptResults, keptPass
		merged = type(prev.merged) == "table" and prev.merged or {}
		merged[#merged + 1] = run.filter
	end
	SpookieUIDB.selfTest = {
		at = date("%Y-%m-%d %H:%M:%S"), version = ns.VERSION, build = build, filter = merged and prev.filter or run.filter,
		aborted = run.aborted, shots = run.shots, results = results, passIds = passIds, passExtra = passExtra,
		merged = merged, firstAt = merged and (prev.firstAt or prev.at) or nil,
	}
end

local function Finish()
	run.done = true
	events:UnregisterAllEvents()
	Toast(nil)
	Prompt(nil)
	local passed, failed, skipped = 0, 0, 0
	for _, result in ipairs(run.results) do
		if result.status == "PASS" then passed = passed + 1
		elseif result.status == "SKIP" then skipped = skipped + 1
		else failed = failed + 1 end
	end
	-- the settings guard: after every restore, before the report is saved
	if run.settings then
		local changed, added = SettingsRestore(run.settings)
		run.settings = nil
		-- a result of its own only when a setting changed; else one line in chat
		if #changed > 0 then
			local result = { id = "settings.guard", group = "Self-test", title = "Your settings are unchanged", checks = 1, failed = 1,
				failures = { Short(("%d setting(s) changed by a test, put back: %s"):format(#changed, table.concat(changed, ", "))) },
				notes = {}, shots = {}, status = "FAIL" }
			if #added > 0 then result.notes[1] = Short("new keys (defaults filled in): " .. table.concat(added, ", ")) end
			run.results[#run.results + 1] = result
			failed = failed + 1
			ReportTest(result)
		else
			Say("your settings: unchanged" .. (#added > 0 and (" (" .. #added .. " new default keys)") or "") .. ".")
		end
	end
	Save()
	if run.aborted then
		Say(("stopped - %s. %d passed, %d failed, %d skipped, %d screenshots%s; everything opened was put back."):format(run.aborted,
			passed, failed, skipped, run.shots, run.shots > 0 and (" (#1-#%d)"):format(run.shots) or ""))
	else
		Say(("%d passed, %d failed%s, %d screenshots%s. /spookie selftest report: the full text."):format(passed, failed,
			skipped > 0 and (", " .. skipped .. " skipped") or "", run.shots, run.shots > 0 and (" (#1-#%d)"):format(run.shots) or ""))
	end
	-- A test that ran (or opened, clicked or changed something before it skipped) touched the client's own frames, and
	-- what Blizzard's code wrote meanwhile may stay tainted until a reload (0.80.0). The options window's Reload asks for
	-- one - never an automatic reload.
	if run.touched then
		local asked = ns.Panel and ns.Panel.AskReload and ns.Panel.AskReload("Reload to clear the test's traces")
		Say("Reload to clear the test's traces: " .. (asked and "Reload in the options window's header, or /rl." or "/rl."))
	end
	local done = run.onDone
	run.co, run.T = nil, nil
	if done then Guard(done)(run) end
end

local function EndTest(status, err)
	local T = run.T
	if not T then return end
	RunRestores(T)
	local result = T.result
	if status then result.status = status
	elseif result.skipReason then result.status = "SKIP"
	else result.status = result.failed > 0 and "FAIL" or "PASS" end
	if err then
		result.error = Short(err)
		result.status = "FAIL"
	end
	-- A guided rerun's result takes the place of the skip it replaces (run.slots); a first run's is added.
	local slot = run.slots and run.slots[run.index]
	if not slot then slot = #run.results + 1 end
	run.results[slot] = result
	if result.needs then run.needDefs[slot] = T.def end
	if result.status ~= "SKIP" or T.touched then run.touched = true end
	ReportTest(result)
	run.T, run.co = nil, nil
	run.index = run.index + 1
end

-- The run stops at once (combat, /spookie selftest stop): the current test's restores run, the report is saved.
local function Abort(reason)
	if not run or run.done then return end
	local test = run.T and run.T.def
	local g = run.guided
	if not test and g and g.key and not run.slots then
		run.aborted = ("%s during the guided pass, waiting for: %s"):format(reason, tostring(g.label))
	else
		run.aborted = ("%s during %s (%d/%d)"):format(reason, test and test.id or "the gap between tests", run.index, #run.list)
	end
	run.token = run.token + 1 -- every pending timer of the run is void
	if run.T then EndTest("ABORTED") end
	Finish()
end

function Step()
	if not run or run.done then return end
	if InCombatLockdown() then Abort("combat started") return end
	generation = generation + 1
	if not run.co then
		local def = run.list[run.index]
		if not def then Guided.Next() return end
		local result = { id = def.id, group = def.group, title = def.title, wave = def.wave, checks = 0, failed = 0,
			failures = {}, notes = {}, shots = {} }
		local T = setmetatable({ def = def, result = result, restores = {} }, TMeta)
		run.T = T
		run.co = coroutine.create(function() def.run(T) end)
		run.toastText = ("Self-test %d/%d: %s..."):format(run.index, #run.list, def.title)
		Toast(run.toastText)
	end
	local T, co = run.T, run.co
	local ok, what, seconds = coroutine.resume(co)
	if run.done or run.T ~= T then return end -- stopped while it ran (combat, /spookie selftest stop)
	if not ok then
		if what == SKIP then EndTest() else EndTest(nil, what) end
		Schedule(GAP)
	elseif coroutine.status(co) == "dead" then
		EndTest()
		Schedule(GAP)
	elseif what == "wait" then
		Schedule(seconds)
	else
		Schedule(0)
	end
end

--------------------------------------------------------------------------------
-- The guided pass: after the run's pass, one window at a time for the tests that skipped waiting for it
--------------------------------------------------------------------------------

local POLL = 0.25 -- seconds between two looks for the window (C_Timer: nothing runs once the pass ends)
local SETTLE = 0.5 -- the window open: its layout settles before its tests run
local IDLE = 600 -- seconds one window may be waited for; then the pass stops as with Stop

local function Tests(n) return ("%d test%s"):format(n, n == 1 and "" or "s") end

-- Each window's tests are run again in their own places of run.results (run.slots); a test that still skips stands.
function Guided.Rerun()
	local g = run.guided
	-- A fight began during the settle: back to waiting (the look waits for its end).
	if InCombatLockdown() then Later(POLL, Guided.Poll) return end
	local slots = g.waiting[g.key]
	local list = {}
	for i, slot in ipairs(slots) do
		list[i] = run.needDefs[slot]
		for _, shot in ipairs(run.results[slot].shots or {}) do run.shotLabels[shot.label] = nil end
	end
	Prompt(nil)
	run.list, run.slots, run.index = list, slots, 1
	Step()
end

function Guided.Poll()
	local g = run.guided
	-- Walking to a trainer or an auctioneer may start a fight: waiting runs no test, so it pauses instead of stopping.
	if InCombatLockdown() then
		if not g.fighting then
			g.fighting = true
			Prompt(g.label, "In combat - waits for the end of the fight")
		end
		Later(POLL, Guided.Poll)
		return
	end
	if g.fighting then
		g.fighting = nil
		Prompt(g.label, ("%s wait for it - window %d of %d"):format(Tests(#g.waiting[g.key]), g.at, #g.keys))
	end
	if GetTime() - g.since > IDLE then
		Say("guided pass stopped after 10 minutes without the window - the tests still waiting stay skipped.")
		Finish()
		return
	end
	local ok, shown = pcall(WINDOWS[g.key].shown)
	if not (ok and shown) then
		Later(POLL, Guided.Poll)
		return
	end
	Prompt(g.label, "Open - running " .. Tests(#g.waiting[g.key]), true)
	Later(SETTLE, Guided.Rerun)
end

-- The next window a skipped test waits for (the first call gathers them from the pass's results), else the end.
function Guided.Next()
	local g = run.guided
	if not g then
		g = { keys = {}, waiting = {}, at = 0 }
		run.guided = g
		local count = 0
		for slot, r in ipairs(run.results) do
			local key = r.status == "SKIP" and r.needs
			if key and WINDOWS[key] and run.needDefs[slot] then
				if not g.waiting[key] then
					g.waiting[key] = {}
					g.keys[#g.keys + 1] = key
				end
				table.insert(g.waiting[key], slot)
				count = count + 1
			end
		end
		table.sort(g.keys, function(a, b) return WINDOWS[a].order < WINDOWS[b].order end)
		if count > 0 then
			Say(("%s skipped for want of a window (%d windows). One at a time at the top of the screen: open it and they run."):format(Tests(count), #g.keys))
		end
	end
	g.at = g.at + 1
	g.key, run.slots, run.T, run.co = g.keys[g.at], nil, nil, nil
	g.since, g.fighting = GetTime(), nil
	if not g.key then Finish() return end
	local n = #g.waiting[g.key]
	g.label = Short(Value(WINDOWS[g.key].label))
	Toast(nil)
	Prompt(g.label, ("%s wait for it - window %d of %d"):format(Tests(n), g.at, #g.keys))
	Say(("%s - %s wait for it (window %d of %d). Skip these or Stop on the prompt, or /spookie selftest stop."):format(g.label,
		Tests(n), g.at, #g.keys))
	Later(0, Guided.Poll)
end

-- The prompt's buttons; only while it waits for a window (its tests are not running).
local function Waiting() return run and not run.done and run.guided and run.guided.key and not run.slots end

function Guided.Skip()
	if not Waiting() then return end
	run.token = run.token + 1 -- this window's look (or its settle) is void
	Guided.Next()
end

function Guided.Stop()
	if not Waiting() then return end
	run.token = run.token + 1
	Say("guided pass stopped - the tests still waiting stay skipped.")
	Finish()
end

events:SetScript("OnEvent", Guard(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		-- Waiting for a window runs no test: Guided.Poll pauses for the fight.
		if not Waiting() then Abort("combat started") end
	elseif run and event == "SCREENSHOT_SUCCEEDED" then
		run.shotPending, run.shotOK = false, true
	elseif run and event == "SCREENSHOT_FAILED" then
		run.shotPending, run.shotOK = false, false
	end
end))

-- Runs the tests the filter picks (SelfTest.Select). opts.onDone(run) after the report. Refused in combat or while a
-- run is going.
function SelfTest.Run(filter, opts)
	if InCombatLockdown() then
		Say("not in combat - run it again when the fight is over.")
		return false
	end
	if run and not run.done then
		Say("a self-test is running already (/spookie selftest stop ends it).")
		return false
	end
	local list = SelfTest.Select(filter)
	if #list == 0 then
		Say(("no test matches '%s' (/spookie selftest list)."):format(tostring(filter or "")))
		return false
	end
	run = { list = list, index = 1, token = (run and run.token or 0) + 1, shots = 0, results = {}, shotLabels = {},
		filter = filter, onDone = opts and opts.onDone, needDefs = {}, settings = SettingsCopy() }
	for _, event in ipairs({ "PLAYER_REGEN_DISABLED", "SCREENSHOT_SUCCEEDED", "SCREENSHOT_FAILED" }) do
		if not C_EventUtils or not C_EventUtils.IsEventValid or C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
	end
	local ids = {}
	for i, def in ipairs(list) do if i <= 6 then ids[#ids + 1] = def.id end end
	if #list > 6 then ids[#ids + 1] = "..." end
	Say(("%d test(s): %s. Hands off the mouse; the screenshots are numbered in the lines below."):format(#list, table.concat(ids, ", ")))
	Schedule(0)
	return true
end

function SelfTest.Running() return run ~= nil and not run.done end
function SelfTest.LastRun() return run end

--------------------------------------------------------------------------------
-- Report text and the command
--------------------------------------------------------------------------------

function SelfTest.ReportText()
	local saved = type(SpookieUIDB) == "table" and SpookieUIDB.selfTest
	if type(saved) ~= "table" then return "No self-test has run yet. /spookie selftest" end
	local out = { ("SpookieUI self-test %s, v%s, client %s, filter '%s'%s"):format(tostring(saved.at), tostring(saved.version),
		tostring(saved.build), tostring(saved.filter or "all"), saved.aborted and (", STOPPED: " .. saved.aborted) or "") }
	local passed, failed, skipped = 0, 0, 0
	for _, r in ipairs(saved.results or {}) do
		if r.status == "PASS" then passed = passed + 1 elseif r.status == "SKIP" then skipped = skipped + 1 else failed = failed + 1 end
		local shots = {}
		for _, s in ipairs(r.shots or {}) do shots[#shots + 1] = ("#%d %s"):format(s.n, s.label) end
		out[#out + 1] = ("%s %s (%d checks, %d failed)%s"):format(r.id, r.status, r.checks or 0, r.failed or 0,
			r.skipReason and (" - " .. r.skipReason) or "")
		if r.error then out[#out + 1] = "   error: " .. r.error end
		for _, f in ipairs(r.failures or {}) do out[#out + 1] = "   - " .. f end
		for _, n in ipairs(r.notes or {}) do out[#out + 1] = "   note: " .. n end
		if #shots > 0 then out[#out + 1] = "   shots: " .. table.concat(shots, ", ") end
	end
	-- The passes as ids (Save keeps them compact); an older saved report has them in results above.
	local extra = type(saved.passExtra) == "table" and saved.passExtra or {}
	for _, id in ipairs(type(saved.passIds) == "table" and saved.passIds or {}) do
		passed = passed + 1
		out[#out + 1] = ("%s PASS"):format(tostring(id))
		if type(extra[id]) == "string" then out[#out + 1] = "   " .. extra[id] end
	end
	out[#out + 1] = ("%d passed, %d failed, %d skipped, %d screenshots"):format(passed, failed, skipped, saved.shots or 0)
	return table.concat(out, "\n")
end

local function PrintList()
	local groups, order = {}, {}
	for _, def in ipairs(SelfTest.Select("all")) do
		if not groups[def.group] then
			groups[def.group] = {}
			order[#order + 1] = def.group
		end
		table.insert(groups[def.group], def.id .. (def.wave and ("(w" .. def.wave .. ")") or ""))
	end
	Say(("%d tests. /spookie selftest [all | group | id | wave N | report | stop]"):format(#tests))
	for _, group in ipairs(order) do DEFAULT_CHAT_FRAME:AddMessage("   " .. group .. ": " .. table.concat(groups[group], ", ")) end
end

-- /spookie selftest <rest>
-- report and stop need no tests; every other word loads them first (one chat line when they cannot load).
function SelfTest.Command(rest)
	rest =(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local word = rest:lower()
	if word ~= "report" and word ~= "stop" and not SelfTest.Load() then
		if InCombatLockdown() then Say("not in combat - run it again when the fight is over.") end
		return
	end
	if word == "list" then
		PrintList()
	elseif word == "report" then
		if ns.ShowCopyWindow then
			ns.ShowCopyWindow("Self-test report (Ctrl+A, Ctrl+C)", SelfTest.ReportText())
		else
			for line in SelfTest.ReportText():gmatch("[^\n]+") do DEFAULT_CHAT_FRAME:AddMessage(line) end
		end
	elseif word == "stop" then
		if SelfTest.Running() then Abort("stopped by /spookie selftest stop") else Say("no self-test is running.") end
	else
		SelfTest.Run(word)
	end
end
