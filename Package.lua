-- The UI package (docs/specs/2026-10-07-installer-and-original-ui.md 3): one format for a whole UI - SpookieUI's
-- settings, the Edit Mode layout, key bindings, action bars, macros and chosen game settings (CVars). Original UI
-- (Original.lua) stores one, Profiles > Export > Whole UI makes one, Data/SpookiePreset.lua ships Spookie's, Import
-- reads one.
--
--   "!SUI-UI1!" .. EncodeBase64(CompressString(SerializeCBOR(pkg)))      (C_EncodingUtil, the profile string's chain)
--   pkg = { v = 1, ver, made, class,                                     -- no character names, no realm
--           settings = { base = "spookie" | "qol" | "neutral", modules = diff },   Profiles' format, diff vs base
--           editMode = { name, text } | { preset = n, name },          C_EditMode.ConvertLayoutInfoToString
--           emSettings = { from = layout text, systems = { { s, i } } }  only those frames' Edit Mode settings, taken from
--                                                                       `from` onto the player's own layout (0.99.199)
--           bindings = { set = 1 | 2, keys = { [command] = { key1, key2 } } },
--           bars = { [slot] = entry },                                  BarSets.ReadSlot entries, 1-120 and 145-180
--           macros = { account = { { n, i, b } }, char = { { n, i, b } } },
--           cvars = { [name] = value },                                 Package.CVARS only
--           showBars = { b2, b3, b4, b5, b6, b7, b8 } }                 GetActionBarToggles: which action bars this
--                                                                       character shows (per character, not in the
--                                                                       layout; written with the Edit Mode part, 0.81.3)
--           chatSizes = { size1, ..., size10 }                          each chat window's font size (per character,
--                                                                       GetChatWindowInfo; with the Edit Mode part, 0.82.1)
--           cdm = { format, classID, layouts, active }                  Blizzard's Cooldown Manager: which spells and
--                                                                       buffs are in which viewer, for this class only
--                                                                       (CooldownManager.lua; 0.98.2)
--           system = { [name] = value }                                 graphics, sound and frame rate: only the names of
--                                                                       Data/SystemSettings.lua (the setup's System
--                                                                       settings part)
-- Every section is optional: a missing one is "not in this package".
--
-- Reading (Package.Decode / Package.Validate) treats every package as someone else's data: size caps before decoding
-- and before inflating, every field's type and size checked, no NaN or infinities, settings through Profiles'
-- validators, bar entries through BarSets', CVars only from the allow-list; what is dropped is counted and said in one
-- line. Nothing is ever run (no loadstring).
--
-- Writing outside SpookieUI (Package.ApplyAndReload): action slots, macros, key bindings and the Edit Mode layout are
-- written only inside the player's click and the interface reloads in the same click (rulebook "Action slots: written
-- from addon code only with a reload right after"): Blizzard's handlers for the events those calls fire run inside them
-- with our taint. Never in combat, never while the cursor holds something. The Edit Mode layout goes through
-- C_EditMode's own functions, never through Blizzard's Edit Mode window code. Macros are never deleted. The Cooldown
-- Manager's string goes through C_CooldownViewer.SetLayoutData alone, last, and only for the player's own class.

local _, ns = ...

local Package = {}
ns.Package = Package

local issecretvalue = issecretvalue or function() return false end

local PREFIX = "!SUI-UI1!"
local FORMAT = 1
local MAX_TEXT = 262144       -- characters before decoding
local MAX_RAW = 196608        -- bytes after Base64, checked before inflating
local MAX_INFLATED = 1048576  -- bytes after inflating
local MAX_FIELDS = 32         -- top-level fields (14 today with system; room for later ones)
local MAX_TABLE = 600         -- entries in any one table
local MAX_BODY = 255          -- a macro body (Blizzard's limit)
local MAX_LAYOUT_TEXT = 16384
local MAX_LAYOUT_NAME = 32
local MAX_MACRO_NAME = 16
local MAX_ICON_PATH = 128
local MAX_COMMAND = 64
local MAX_CVAR_VALUE = 64
local MAX_ID = 2147483647
local BIG = 1e9
local ACCOUNT_RESERVE = 40    -- account macro slots Spookie's package never takes (room left for the player's own)
Package.PREFIX, Package.FORMAT, Package.MAX_TEXT = PREFIX, FORMAT, MAX_TEXT

-- The game settings a package may carry: the gameplay and interface values of Data/Preset.lua and every CVar an option
-- of ours sets. Never graphics, sound, account or script CVars (Performance's rows are graphics: not here);
-- those are the package's system part (Package.SYSTEM).
Package.CVARS = {}
for _, name in ipairs({
	-- nameplates (Data/Preset.lua, Nameplates > General and Which plates)
	"nameplateShowEnemies", "nameplateShowClassColor", "nameplateShowFriendlyClassColor", "nameplateSize", "nameplateStyle",
	"nameplateAuraScale", "nameplateDebuffPadding", "nameplateCastBarDisplay", "nameplateFriendlyPlayerAuraDisplay",
	"nameplateThreatDisplay", "nameplateInfoDisplay", "nameplateStackingTypes", "nameplateMaxDistance",
	"nameplateMinScaleDistance", "nameplateMinAlphaDistance", "nameplateMinAlpha", "nameplateMinScale",
	"nameplateOccludedAlphaMult", "nameplateOverlapH", "nameplateOverlapV", "nameplateSelectedAlpha", "nameplateSelectedScale",
	"nameplateShowAll", "nameplateShowEnemyGuardians", "nameplateShowEnemyMinions", "nameplateShowEnemyMinus",
	"nameplateShowEnemyPets", "nameplateShowEnemyTotems", "nameplateShowFriendlyNpcs", "nameplateShowFriendlyPlayerGuardians",
	"nameplateShowFriendlyPlayerMinions", "nameplateShowFriendlyPlayerPets", "nameplateShowFriendlyPlayerTotems",
	"nameplateShowFriendlyPlayers", "nameplateShowOffscreen",
	-- camera and control
	"cameraDistanceMaxZoomFactor", "cameraPitchMoveSpeed", "cameraYawMoveSpeed", "cameraSmoothStyle", "deselectOnClick",
	"SpellQueueWindow", "interactOnLeftClick", "minimapShowPlayerCoords", "raidOptionDisplayMainTankAndAssist", "softTargetInteract", "UnitNameFriendlySpecialNPCName", "UnitNameNPC", "UnitNameHostleNPC", "UnitNameInteractiveNPC", "ShowQuestUnitCircles",
	-- interface
	"autoLootDefault", "combinedBags", "countdownForCooldowns", "damageMeterEnabled", "showTargetOfTarget", "statusText",
	"statusTextDisplay", "showSwingTimer", "raidFramesDisplayClassColor", "raidFramesDisplayPowerBars",
	"ReplaceMyPlayerPortrait", "occludedSilhouettePlayer", "chatBubblesRaid", "whisperMode", "showTimestamps",
	"timeMgrUseLocalTime", "timeMgrUseMilitaryTime", "profanityFilter", "autoQuestWatch", "autoQuestProgress",
	"buffDurations", "showTutorials",
	-- the Cooldown Manager on, and its spells not learned yet shown (its layouts are the package's cdm)
	"cooldownViewerEnabled", "cooldownViewerShowUnlearned",
	-- the UI scale: the same scale lays an Edit Mode layout out the same on any resolution of the same shape
	"useUiScale", "uiScale",
}) do Package.CVARS[name] = true end
-- Data/Preset.lua's own list joins the allow-list as it grows.
if ns.Data and ns.Data.Preset and type(ns.Data.Preset.cvars) == "table" then
	for name in pairs(ns.Data.Preset.cvars) do Package.CVARS[name] = true end
end

-- The system settings a package may carry (graphics, sound, frame rate): Data/SystemSettings.lua's names only.
local SYSTEM = ns.Data and ns.Data.SystemSettings
Package.SYSTEM = SYSTEM

--------------------------------------------------------------------------------
-- Small helpers
--------------------------------------------------------------------------------

local Plain, Call = ns.Plain, ns.Call

local function CountTo(t, limit)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
		if n > limit then break end
	end
	return n
end

local function Finite(x) return type(x) == "number" and x > -BIG and x < BIG end
local function Whole(x) return Finite(x) and x % 1 == 0 end

local Copy = ns.Copy
Package.Copy = Copy

local function Now()
	local t = type(time) == "function" and time() or nil
	return type(t) == "number" and t or 0
end


local function MacroLimits()
	if ns.BarSets and ns.BarSets.MacroLimits then return ns.BarSets.MacroLimits() end
	local consts = rawget(_G, "Constants") and Constants.MacroConsts
	return consts and Plain(consts.MAX_ACCOUNT_MACROS, "number") or 120, consts and Plain(consts.MAX_CHARACTER_MACROS, "number") or 30
end

-- Edit Mode: how many preset layouts come before the saved ones in the layout index (EditModeManager.lua MakeNewLayout:
-- the first saved layout is NumValues + 1), and how many layouts of one type the client allows.
local function NumPresets()
	local meta = Enum and Enum.EditModePresetLayoutsMeta
	local n = meta and Plain(meta.NumValues, "number")
	return (n and n >= 0 and n <= 10) and n or 3
end
local function MaxLayouts()
	local consts = rawget(_G, "Constants") and Constants.EditModeConsts
	local n = consts and Plain(consts.EditModeMaxLayoutsPerType, "number")
	return (n and n > 0) and n or 5
end
local function AccountType()
	local t = Enum and Enum.EditModeLayoutType
	return t and Plain(t.Account, "number") or 1
end
-- A character layout: only this character sees it (GetLayouts lists the account's and this character's own), and the
-- limit is per type (Blizzard_EditMode EditModeManager.lua AreLayoutsOfTypeMaxed: 5 account and 5 character).
local function CharacterType()
	local t = Enum and Enum.EditModeLayoutType
	return t and Plain(t.Character, "number") or 2
end
Package.NumPresets, Package.MaxLayouts = NumPresets, MaxLayouts

-- A binding command as GetBinding names it ("ACTIONBUTTON1", "CLICK SomeButton:LeftButton"); nothing else is taken.
local function ValidCommand(command)
	return type(command) == "string" and #command >= 1 and #command <= MAX_COMMAND and command:match("^[%w_:%- ]+$") ~= nil
end
local function ValidKey(key)
	if ns.BarSets and ns.BarSets.ValidKey then return ns.BarSets.ValidKey(key) end
	return type(key) == "string" and #key >= 1 and #key <= 32 and key:match("^[%w%p]+$") ~= nil and not key:find("|", 1, true)
end

--------------------------------------------------------------------------------
-- Making a package (read only, any time out of combat)
--------------------------------------------------------------------------------

-- The active Edit Mode layout: { name, text } for a saved one, { preset = n, name } for one of Blizzard's presets; nil
-- when the client cannot say.
function Package.ReadEditMode()
	local EM = C_EditMode
	if type(EM) ~= "table" or type(EM.GetLayouts) ~= "function" then return nil end
	local info = Call(EM.GetLayouts)
	if type(info) ~= "table" then return nil end
	local active = Plain(info.activeLayout, "number")
	if not active then return nil end
	local presets = NumPresets()
	if active >= 1 and active <= presets then
		local names = { "Modern", "Classic", "Gamepad" }
		return { preset = active, name = names[active] }
	end
	local layout = type(info.layouts) == "table" and info.layouts[active - presets] or nil
	if type(layout) ~= "table" then return nil end
	local text = Plain(Call(EM.ConvertLayoutInfoToString, layout), "string")
	if not text or #text > MAX_LAYOUT_TEXT then return nil end
	local name = Plain(layout.layoutName, "string") or "Layout"
	-- The screen it was made on, in UIParent units: another screen fits it (FitLayout, 0.99.1).
	local width, height = Plain(Call(UIParent.GetWidth, UIParent), "number"), Plain(Call(UIParent.GetHeight, UIParent), "number")
	return { name = name:sub(1, MAX_LAYOUT_NAME), text = text, width = width and math.floor(width + 0.5), height = height and math.floor(height + 0.5) }
end

-- The keys as last read (up to 4,000 GetBinding calls): read again only after UPDATE_BINDINGS (the client sends it
-- after every SetBinding, SaveBindings and LoadBindings, and when the keys load at login), after our own writes
-- (Package.KeysChanged), or when the binding set or the number of commands is not the one read. Audit #15.
local bindingsRead, bindingsDirty = nil, true
-- The last snapshot ({ at = GetTime(), scope, pkg }): reused within the same frame and scope, so the logout's two
-- readers (Setup.KeepMine, Profiles.SaveUI) read the UI once. Every caller gets its own copy.
local lastSnapshot
-- One flag: the keys changed since the last read. Listened to only while a read is kept (plan 2026-10-12 Task 29: an
-- Off login registers nothing); the first UPDATE_BINDINGS after a read drops it and lets go, the next read listens again.
local keyWatch = CreateFrame("Frame")
keyWatch:SetScript("OnEvent", function(self)
	bindingsDirty, lastSnapshot = true, nil
	self:UnregisterEvent("UPDATE_BINDINGS")
end)

local function ScanBindings(set, total)
	Package.stats.bindingReads = (Package.stats.bindingReads or 0) + 1
	local keys, count = {}, 0
	for i = 1, math.min(total, 4000) do
		local command, _, key1, key2 = Call(GetBinding, i)
		command = Plain(command, "string")
		local list = {}
		if ValidKey(Plain(key1, "string")) then list[#list + 1] = key1 end
		if ValidKey(Plain(key2, "string")) then list[#list + 1] = key2 end
		if #list > 0 and ValidCommand(command) and not keys[command] and count < MAX_TABLE then
			keys[command] = list
			count = count + 1
		end
	end
	return { set = (set == 1 or set == 2) and set or 1, keys = keys }
end

-- Every command that has a key: { set, keys = { [command] = { key1, key2 } } } (a copy of the last read while the
-- keys are unchanged).
function Package.ReadBindings()
	local set = Plain(Call(GetCurrentBindingSet), "number")
	local total = Plain(Call(GetNumBindings), "number") or 0
	local last = bindingsRead
	if bindingsDirty or not last or last.rawSet ~= set or last.total ~= total then
		last = { rawSet = set, total = total, read = ScanBindings(set, total) }
		-- No commands yet (the keys not loaded): nothing kept, the next call reads again.
		bindingsRead, bindingsDirty = total > 0 and last or nil, total <= 0
		if bindingsRead then keyWatch:RegisterEvent("UPDATE_BINDINGS") end
	end
	return Copy(last.read)
end

-- Our own key writes (a restore, a bar set's keys): the next read is a fresh one, also within the same frame.
function Package.KeysChanged()
	bindingsDirty, lastSnapshot = true, nil
end

-- A snapshot taken earlier in this frame is not reused (the logout handler starts with this).
function Package.ForgetSnapshot()
	lastSnapshot = nil
end

-- Which of action bars 2-8 this character shows (Settings > Action Bars; kept per character, not in the layout).
function Package.ReadBarToggles()
	if type(GetActionBarToggles) ~= "function" then return nil end
	local out = { Call(GetActionBarToggles) }
	for i = 1, 7 do
		if issecretvalue(out[i]) then return nil end
		out[i] = out[i] and true or false
	end
	for i = #out, 8, -1 do out[i] = nil end
	return out
end

-- Each chat window's font size (Blizzard keeps them per character): { size1, ..., size10 }.
function Package.ReadChatSizes()
	if type(GetChatWindowInfo) ~= "function" then return nil end
	local out = {}
	for i = 1, (tonumber(NUM_CHAT_WINDOWS) or 10) do
		local _, size = Call(GetChatWindowInfo, i)
		if type(size) ~= "number" or issecretvalue(size) or not Finite(size) then return nil end
		out[i] = size
	end
	return out
end

-- The macros, account and this character's: { account = { { n, i, b } }, char = { ... } }.
function Package.ReadMacros()
	local out = { account = {}, char = {} }
	local list = ns.BarSets and ns.BarSets.Macros and ns.BarSets.Macros() or {}
	for _, m in ipairs(list) do
		local into = m.character and out.char or out.account
		into[#into + 1] = { n = m.name, i = m.icon, b = m.body or "" }
	end
	return out
end

-- The allow-listed game settings as the player has them: a CVar one of our options set gives the player's own value
-- (its backup), not ours.
function Package.ReadCVars()
	local CV = ns.CVarBackup
	local out = {}
	for name in pairs(Package.CVARS) do
		local value = CV and CV.Was(name) or (CV and CV.Read(name)) or nil
		if value == nil and not CV then
			local ok, v = pcall(GetCVar, name)
			if ok and not issecretvalue(v) and v ~= nil then value = tostring(v) end
		end
		if type(value) == "string" and #value <= MAX_CVAR_VALUE then out[name] = value end
	end
	return out
end

-- The player's system settings as they are now, for the names given (a list or a { [name] = any } table); only the
-- names of Data/SystemSettings.lua the client has. Original UI keeps these before the setup writes any
-- (Original.KeepSystem): they are not in a snapshot.
function Package.ReadSystem(names)
	local out = {}
	if not SYSTEM then return out end
	local CV = ns.CVarBackup
	local list = {}
	if type(names) == "table" and names[1] ~= nil then list = names else for name in pairs(names or {}) do list[#list + 1] = name end end
	for _, name in ipairs(list) do
		if SYSTEM.CVARS[name] then
			local value = CV and CV.Read(name)
			if type(value) == "string" and #value <= MAX_CVAR_VALUE then out[name] = value end
		end
	end
	return out
end

-- The SpookieUI settings in use: the profile's base and its difference from it.
function Package.ReadSettings()
	local P = ns.Profiles
	local active = P and P.Active()
	if not (active and P.Exists(active)) then return nil end
	return { base = P.BaseOf(active), modules = P.Diff(active) }
end

-- The whole UI as a package. scope: "all" (default), "account" (settings, layout, account macros, account-wide keys,
-- CVars) or "char" (bars, the Cooldown Manager, this character's macros, per-character keys, class). Read only.
function Package.Snapshot(scope)
	scope = scope or "all"
	local now = type(GetTime) == "function" and GetTime() or nil
	local memo = lastSnapshot
	if memo and now and memo.at == now and memo.scope == scope then return Copy(memo.pkg) end
	local account, char = scope ~= "char", scope ~= "account"
	local pkg = { v = FORMAT, ver = ns.VERSION, made = Now() }
	local _, class = UnitClass("player")
	class = Plain(class, "string")
	if char and class then pkg.class = class end
	if account then
		pkg.settings = Package.ReadSettings()
		pkg.editMode = Package.ReadEditMode()
		pkg.cvars = Package.ReadCVars()
	end
	local bindings = Package.ReadBindings()
	if (bindings.set == 2 and char) or (bindings.set ~= 2 and account) then pkg.bindings = bindings end
	local macros = Package.ReadMacros()
	if account or char then
		pkg.macros = { account = account and macros.account or nil, char = char and macros.char or nil }
	end
	if char then pkg.showBars, pkg.chatSizes = Package.ReadBarToggles(), Package.ReadChatSizes() end
	if char and ns.BarSets and ns.BarSets.Snapshot then
		local ok, set = pcall(ns.BarSets.Snapshot, false)
		if ok and type(set) == "table" and type(set.slots) == "table" then pkg.bars = set.slots end
	end
	-- This class's Cooldown Manager; none when the game's data cannot be read (CooldownManager.lua: fails closed).
	if char and ns.CDM then
		local ok, part = pcall(ns.CDM.Read)
		if ok and type(part) == "table" then pkg.cdm = part end
	end
	lastSnapshot = now and { at = now, scope = scope, pkg = pkg } or nil
	return Copy(pkg)
end

--------------------------------------------------------------------------------
-- Reading a package (someone else's data)
--------------------------------------------------------------------------------

local function CleanMacro(entry)
	if type(entry) ~= "table" or CountTo(entry, 4) > 4 then return nil end
	local n, b, i = entry.n, entry.b, entry.i
	if type(n) ~= "string" or #n > MAX_MACRO_NAME or type(b) ~= "string" or #b > MAX_BODY then return nil end
	n = n:gsub("%c", "")
	b = b:gsub("[%z\1-\9\11-\31\127]", "") -- control characters out; a body keeps its line breaks
	if i ~= nil then
		if type(i) == "number" then
			if not (Whole(i) and i >= 1 and i <= MAX_ID) then i = nil end
		elseif type(i) == "string" then
			if #i > MAX_ICON_PATH or i:find("[%c|]") then i = nil end
		else
			i = nil
		end
	end
	return { n = n, i = i, b = b }
end

local function CheckEditMode(data, report)
	if type(data) ~= "table" or CountTo(data, 5) > 5 then report.layout = report.layout + 1 return nil end -- name, text, width, height (+ exact)
	local name = data.name
	if name ~= nil and not (type(name) == "string" and #name >= 1 and #name <= MAX_LAYOUT_NAME and not name:find("[%c|]")) then name = nil end
	if data.preset ~= nil then
		if Whole(data.preset) and data.preset >= 1 and data.preset <= NumPresets() then return { preset = data.preset, name = name } end
		report.layout = report.layout + 1
		return nil
	end
	local text = data.text
	local EM = C_EditMode
	if type(text) ~= "string" or text == "" or #text > MAX_LAYOUT_TEXT or not name or type(EM) ~= "table" then
		report.layout = report.layout + 1
		return nil
	end
	if type(EM.IsValidLayoutName) == "function" then
		local ok, valid = pcall(EM.IsValidLayoutName, name)
		if not ok or valid ~= true then report.layout = report.layout + 1 return nil end
	end
	local ok, info = pcall(EM.ConvertStringToLayoutInfo, text)
	if not ok or type(info) ~= "table" then report.layout = report.layout + 1 return nil end
	-- The maker's screen (0.99.1): kept only as two plausible sizes; without it the layout goes in as it is.
	local function Size(v) return Whole(v) and v >= 200 and v <= 20000 and v or nil end
	local width, height = Size(data.width), Size(data.height)
	if not (width and height) then width, height = nil, nil end
	return { name = name, text = text, width = width, height = height }
end

-- Edit Mode settings only (0.99.199, the user 2026-11-23: "..."): `from` is a
-- layout string, `systems` the frames ({ s = Enum.EditModeSystem value, i = systemIndex or nil }) whose settings are
-- taken from it; the player's own layout keeps every place and every other frame (WriteEmSettings).
local MAX_EM_SYSTEMS = 32
local function CheckEmSettings(data, report)
	local EM = C_EditMode
	if type(data) ~= "table" or CountTo(data, 2) > 2 or type(data.from) ~= "string" or data.from == "" or #data.from > MAX_LAYOUT_TEXT
		or type(data.systems) ~= "table" or CountTo(data.systems, MAX_EM_SYSTEMS) > MAX_EM_SYSTEMS or type(EM) ~= "table" then
		report.layout = report.layout + 1
		return nil
	end
	local ok, info = pcall(EM.ConvertStringToLayoutInfo, data.from)
	if not ok or type(info) ~= "table" or type(info.systems) ~= "table" then report.layout = report.layout + 1 return nil end
	local systems = {}
	for _, s in ipairs(data.systems) do
		if type(s) == "table" and CountTo(s, 3) <= 3 and Whole(s.s) and s.s >= 0 and s.s <= 64 and (s.i == nil or (Whole(s.i) and s.i >= 0 and s.i <= 64))
			and (s.p == nil or s.p == true) then
			systems[#systems + 1] = { s = s.s, i = s.i, p = s.p }
		else
			report.layout = report.layout + 1
		end
	end
	if #systems == 0 then return nil end
	return { from = data.from, systems = systems }
end

local function CheckBindings(data, report)
	if type(data) ~= "table" or CountTo(data, 2) > 2 or not (data.set == 1 or data.set == 2) or type(data.keys) ~= "table" then
		report.keys = report.keys + 1
		return nil
	end
	if CountTo(data.keys, MAX_TABLE) > MAX_TABLE then report.keys = report.keys + 1 return nil end
	local out = { set = data.set, keys = {} }
	for command, keys in pairs(data.keys) do
		local list = {}
		if ValidCommand(command) and type(keys) == "table" and CountTo(keys, 4) <= 4 then
			for i = 1, 4 do
				local key = keys[i]
				if ValidKey(key) then list[#list + 1] = key end
			end
		end
		if #list > 0 then out.keys[command] = list else report.keys = report.keys + 1 end
	end
	return out
end

local function CheckBars(data, report)
	local B = ns.BarSets
	if type(data) ~= "table" or not (B and B.CleanEntry and B.IS_SLOT) or CountTo(data, MAX_TABLE) > MAX_TABLE then
		report.slots = report.slots + 1
		return nil
	end
	local out = {}
	for slot, entry in pairs(data) do
		local clean = Whole(slot) and B.IS_SLOT[slot] and B.CleanEntry(entry) or nil
		if clean then out[slot] = clean else report.slots = report.slots + 1 end
	end
	return out
end

local function CheckMacros(data, report)
	if type(data) ~= "table" or CountTo(data, 2) > 2 then report.macros = report.macros + 1 return nil end
	local maxAccount, maxCharacter = MacroLimits()
	local out = {}
	for _, scope in ipairs({ { "account", maxAccount }, { "char", maxCharacter } }) do
		local list = data[scope[1]]
		if list ~= nil then
			if type(list) ~= "table" or CountTo(list, scope[2]) > scope[2] then
				report.macros = report.macros + 1
			else
				local clean = {}
				for i = 1, scope[2] do
					local entry = list[i]
					if entry ~= nil then
						local m = CleanMacro(entry)
						if m then clean[#clean + 1] = m else report.macros = report.macros + 1 end
					end
				end
				-- Entries under keys that are not 1..n are left out too.
				for k in pairs(list) do
					if not (Whole(k) and k >= 1 and k <= scope[2]) then report.macros = report.macros + 1 end
				end
				out[scope[1]] = clean
			end
		end
	end
	return out
end

local function CheckCVars(data, report)
	if type(data) ~= "table" or CountTo(data, MAX_TABLE) > MAX_TABLE then report.cvars = report.cvars + 1 return nil end
	local out = {}
	for name, value in pairs(data) do
		if type(value) == "number" and Finite(value) then value = tostring(value) end
		if type(name) == "string" and Package.CVARS[name] and type(value) == "string" and #value <= MAX_CVAR_VALUE then
			out[name] = value
		else
			report.cvars = report.cvars + 1
		end
	end
	return out
end

-- System settings: Data/SystemSettings.lua's names, each a number (every one of them is numeric) as text.
local function CheckSystem(data, report)
	if type(data) ~= "table" or not SYSTEM or CountTo(data, MAX_TABLE) > MAX_TABLE then report.system = report.system + 1 return nil end
	local out = {}
	for name, value in pairs(data) do
		if type(value) == "number" and Finite(value) then value = tostring(value) end
		if type(name) == "string" and SYSTEM.CVARS[name] and type(value) == "string" and #value <= MAX_CVAR_VALUE and tonumber(value) ~= nil then
			out[name] = value
		else
			report.system = report.system + 1
		end
	end
	return out
end

-- RestedXP Guides' settings (an AceDB profile: the whole UI's export carries them, 0.99.28): plain values only - string
-- keys (or a frame's numbered points), strings, numbers and booleans, tables at most 4 deep and 400 entries.
local function CheckRXP(data, report)
	local count = 0
	local function Clean(t, depth)
		if type(t) ~= "table" or depth > 4 then return nil end
		local out = {}
		for k, v in pairs(t) do
			count = count + 1
			if count > 400 then return nil end
			if type(k) == "string" or (type(k) == "number" and Finite(k)) then
				local tv = type(v)
				if tv == "table" then out[k] = Clean(v, depth + 1)
				elseif tv == "string" and #v <= 200 then out[k] = v
				elseif tv == "number" and Finite(v) then out[k] = v
				elseif tv == "boolean" then out[k] = v end
			end
		end
		return out
	end
	local out = Clean(data, 1)
	if not out then report.rxp = (report.rxp or 0) + 1 end
	return out
end

-- A package table (from a string, Data/SpookiePreset.lua or the SavedVariables) checked: the clean package and a report
-- of what was left out ({ settings, layout, keys, slots, macros, cvars, cdm, system }), or nil and an error key
-- (Package.ERRORS).
-- A table refused for its shape that a later SpookieUI wrote (its ver newer than ours) is "format", not "foreign".
local function Newer(data)
	local ver = data.ver
	return type(ver) == "string" and #ver <= 16 and ns.Profiles and ns.Profiles.CompareVersions
		and ns.Profiles.CompareVersions(ver, ns.VERSION) > 0 or false
end

function Package.Validate(data)
	if type(data) ~= "table" then return nil, "foreign" end
	if CountTo(data, MAX_FIELDS) > MAX_FIELDS then return nil, Newer(data) and "format" or "foreign" end
	if not (Whole(data.v) and data.v >= 1) then return nil, "foreign" end
	if data.v > FORMAT then return nil, "format" end
	if type(data.ver) ~= "string" or #data.ver > 16 or not data.ver:match("^%d+%.%d+%.%d+$") then return nil, "foreign" end
	local pkg = { v = FORMAT, ver = data.ver }
	if Finite(data.made) and data.made >= 0 then pkg.made = math.floor(data.made) end
	if type(data.class) == "string" and #data.class <= 16 and data.class:match("^%u+$") then pkg.class = data.class end
	local report = { settings = 0, layout = 0, keys = 0, slots = 0, macros = 0, cvars = 0, cdm = 0, system = 0, rxp = 0 }
	if data.cdm ~= nil then
		local part, dropped = nil, 1
		if ns.CDM then part, dropped = ns.CDM.Check(data.cdm) end
		pkg.cdm = part
		report.cdm = report.cdm + (dropped or 0)
	end
	if data.settings ~= nil then
		local s = data.settings
		local checked
		if type(s) == "table" and CountTo(s, 2) <= 2 and (s.base == "spookie" or s.base == "qol" or s.base == "neutral") and ns.Profiles and ns.Profiles.CheckModules then
			checked = ns.Profiles.CheckModules(s.modules, s.base, data.ver)
		end
		if checked then
			pkg.settings = { base = checked.base, modules = checked.modules }
			report.settings = report.settings + checked.unknown + checked.invalid
		else
			report.settings = report.settings + 1
		end
	end
	if data.editMode ~= nil then pkg.editMode = CheckEditMode(data.editMode, report) end
	if data.emSettings ~= nil then pkg.emSettings = CheckEmSettings(data.emSettings, report) end
	if data.bindings ~= nil then pkg.bindings = CheckBindings(data.bindings, report) end
	if data.bars ~= nil then pkg.bars = CheckBars(data.bars, report) end
	if data.macros ~= nil then pkg.macros = CheckMacros(data.macros, report) end
	if data.cvars ~= nil then pkg.cvars = CheckCVars(data.cvars, report) end
	if data.system ~= nil then pkg.system = CheckSystem(data.system, report) end
	if data.rxp ~= nil then pkg.rxp = CheckRXP(data.rxp, report) end
	if data.showBars ~= nil then
		local ok = type(data.showBars) == "table" and CountTo(data.showBars, 7) == 7
		for i = 1, 7 do ok = ok and type(data.showBars[i]) == "boolean" end
		if ok then pkg.showBars = { unpack(data.showBars, 1, 7) } else report.layout = report.layout + 1 end
	end
	if data.chatSizes ~= nil then
		local sizes, ok = data.chatSizes, type(data.chatSizes) == "table" and CountTo(data.chatSizes, 20) <= 20
		local out = {}
		for i = 1, 20 do
			local size = ok and sizes[i]
			if size ~= nil and size ~= false then
				-- 0: a chat window never set up (GetChatWindowInfo), nothing to write.
				if Finite(size) and size >= 6 and size <= 40 then out[i] = size elseif size ~= 0 then ok = false end
			end
		end
		if ok and next(out) then pkg.chatSizes = out elseif not ok then report.layout = report.layout + 1 end
	end
	return pkg, report
end

Package.ERRORS = {
	long = { "Too long to be a SpookieUI UI.", "danger" },
	foreign = { "This is not a SpookieUI UI.", "danger" },
	format = { "Made by a newer SpookieUI - update to import it.", "danger" },
	client = { "This client cannot read UI strings.", "danger" },
}

-- A pasted string to (package, report), or nil and an error key ("empty" for nothing at all). Never changes anything.
local CAPS = { text = MAX_TEXT, raw = MAX_RAW, inflated = MAX_INFLATED } -- SettingsText.Decode: a later "!SUI-UI2!" is "format"
function Package.Decode(text)
	local data, err = ns.SettingsText.Decode(text, PREFIX, CAPS)
	if not data then return nil, err end
	return Package.Validate(data)
end

-- A package as a string; nil and "client" when this client cannot.
function Package.Encode(pkg)
	if type(pkg) ~= "table" then return nil, "foreign" end
	return ns.SettingsText.Encode(PREFIX, pkg)
end

-- Bytes per section after serialising (the self-test prints them), and the whole string's length.
function Package.Sizes(pkg)
	local E = ns.SettingsText.Codec()
	local out = {}
	if not (E and type(pkg) == "table") then return out end
	for _, key in ipairs({ "settings", "editMode", "bindings", "bars", "macros", "cvars", "cdm", "system" }) do
		if pkg[key] ~= nil then
			local ok, raw = pcall(E.SerializeCBOR, pkg[key])
			out[key] = ok and type(raw) == "string" and #raw or 0
		end
	end
	local text = Package.Encode(pkg)
	out.total = text and #text or 0
	return out
end

local function Plural(n, word) return ("%d %s%s"):format(n, word, n == 1 and "" or "s") end

-- What was left out, in one line ("3 settings and 1 macro were left out."), or nil.
function Package.Note(report)
	if type(report) ~= "table" then return nil end
	local parts = {}
	for _, item in ipairs({ { "settings", "setting" }, { "layout", "layout" }, { "keys", "key binding" }, { "slots", "bar slot" },
		{ "macros", "macro" }, { "cvars", "game setting" }, { "cdm", "Cooldown Manager entry", "Cooldown Manager entries" },
		{ "system", "system setting" } }) do
		local n = tonumber(report[item[1]]) or 0
		if n > 0 then parts[#parts + 1] = item[3] and n ~= 1 and ("%d %s"):format(n, item[3]) or Plural(n, item[2]) end
	end
	if #parts == 0 then return nil end
	local text = #parts == 1 and parts[1] or (table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts])
	local total = 0
	for _, key in ipairs({ "settings", "layout", "keys", "slots", "macros", "cvars", "cdm", "system" }) do total = total + (tonumber(report[key]) or 0) end
	return text .. (total == 1 and " was" or " were") .. " left out."
end

-- What a package holds: { settings = n, layout = name or nil, keys = n, slots = n, macros = n, cvars = n, class,
-- cdm = spells and buffs the Cooldown Manager part places, cdmLayouts = its layouts, system = n }.
function Package.Summary(pkg)
	local out = { settings = 0, keys = 0, slots = 0, macros = 0, cvars = 0, cdm = 0, cdmLayouts = 0, system = 0 }
	if type(pkg) ~= "table" then return out end
	if pkg.cdm and ns.CDM then out.cdm, out.cdmLayouts = ns.CDM.Count(pkg.cdm) end
	if pkg.settings and ns.Profiles then out.settings = ns.Profiles.Describe(pkg.settings.modules or {}).settings end
	if pkg.editMode then out.layout = pkg.editMode.name or (pkg.editMode.preset and "Preset") or "Layout" end
	out.emSettings = pkg.emSettings and #(pkg.emSettings.systems or {}) or 0
	for _ in pairs(pkg.bindings and pkg.bindings.keys or {}) do out.keys = out.keys + 1 end
	for _ in pairs(pkg.bars or {}) do out.slots = out.slots + 1 end
	for _, scope in ipairs({ "account", "char" }) do out.macros = out.macros + #((pkg.macros and pkg.macros[scope]) or {}) end
	for _ in pairs(pkg.cvars or {}) do out.cvars = out.cvars + 1 end
	for _ in pairs(pkg.system or {}) do out.system = out.system + 1 end
	out.class = pkg.class
	out.has = { settings = pkg.settings ~= nil, editMode = pkg.editMode ~= nil, bindings = pkg.bindings ~= nil, bars = pkg.bars ~= nil,
		macros = pkg.macros ~= nil and out.macros > 0, cvars = pkg.cvars ~= nil and out.cvars > 0, cdm = pkg.cdm ~= nil,
		system = out.system > 0, rxp = type(pkg.rxp) == "table" and next(pkg.rxp) ~= nil, emSettings = out.emSettings > 0 }
	return out
end

-- Spookie's own package (Data/SpookiePreset.lua), decoded once; nil while the file carries none.
local spookie, spookieRead
function Package.Spookie()
	if spookieRead then return spookie end
	spookieRead = true
	local data = ns.Data and ns.Data.SpookiePreset
	local text = data and data.text
	if type(text) == "string" and text ~= "" then
		local pkg = Package.Decode(text)
		spookie = pkg
	elseif data and type(data.package) == "table" then
		-- The package as a table (docs/tools/makepreset.lua, from Spookie's own SavedVariables), with bar slots for each
		-- class he plays: this character's class gets its own, any other class none. Checked like any package.
		local raw = {}
		for key, value in pairs(data.package) do raw[key] = value end
		local class = ns.BarSets and ns.BarSets.PlayerClass and ns.BarSets.PlayerClass()
		local bars = class and type(data.barsByClass) == "table" and data.barsByClass[class] or nil
		-- His Cooldown Manager the same way (0.98.2): this class's, any other class none.
		local cdm = class and type(data.cdmByClass) == "table" and data.cdmByClass[class] or nil
		raw.class, raw.bars, raw.cdm = (bars or cdm) and class or nil, bars, cdm
		spookie = Package.Validate(raw)
	end
	return spookie
end
-- Spookie's Quality of life (Data/SpookiePreset.lua qol, from his QoL profile): SpookieUI settings only, as the
-- difference from a fresh install's, checked like an import. nil while the file carries none.
local spookieQol, spookieQolRead
function Package.SpookieQol()
	if spookieQolRead then return spookieQol end
	spookieQolRead = true
	local data = ns.Data and ns.Data.SpookiePreset
	local qol = data and data.qol
	if type(qol) == "table" and type(qol.modules) == "table" and ns.Profiles and ns.Profiles.CheckModules then
		-- Written by the version in qol.ver (the package's before makepreset wrote one there).
		local ver = type(qol.ver) == "string" and qol.ver or (type(data.package) == "table" and data.package.ver or nil)
		local checked = ns.Profiles.CheckModules(qol.modules, "neutral", ver)
		spookieQol = checked and checked.modules or nil
	end
	return spookieQol
end

function Package.ForgetSpookie() spookie, spookieRead, spookieQol, spookieQolRead = nil, false, nil, false end -- the harness swaps the preset

-- Quality of life's defaults history (Task 37): every Quality of life default a new preset changed, as makepreset found
-- it ({ ver, module, key, old }, the preset's qolHistory). A qol profile or string written before keeps what it meant.
-- An entry Migrations refuses (its asserts) is skipped and reported with its stack, not swallowed (audit 2026-11-20 H4).
do
	local preset = ns.Data and ns.Data.SpookiePreset
	for _, entry in ipairs(type(preset) == "table" and type(preset.qolHistory) == "table" and preset.qolHistory or {}) do
		if type(entry) == "table" and entry.old ~= nil and type(entry.module) == "string" and type(entry.key) == "string" then
			ns.GuardCall("ui package", ns.Migrations.DefaultChanged, entry.ver, "qol", entry.module, entry.key, entry.old)
		end
	end
end

--------------------------------------------------------------------------------
-- What applying would change (read only)
--------------------------------------------------------------------------------

local function CurrentBindings()
	local out = {}
	local total = Plain(Call(GetNumBindings), "number") or 0
	for i = 1, math.min(total, 4000) do
		local command, _, key1, key2 = Call(GetBinding, i)
		command = Plain(command, "string")
		if command then
			local list = {}
			if Plain(key1, "string") then list[#list + 1] = key1 end
			if Plain(key2, "string") then list[#list + 1] = key2 end
			if #list > 0 then out[command] = list end
		end
	end
	return out
end

local function SameKeys(a, b)
	local seen = {}
	for _, k in ipairs(a or {}) do seen[k] = true end
	for _, k in ipairs(b or {}) do if not seen[k] then return false end seen[k] = nil end
	return next(seen) == nil
end

-- The bars of a package as a bar set, or nil and why ("class": made by another class).
local function BarSet(pkg)
	if type(pkg.bars) ~= "table" then return nil end
	local B = ns.BarSets
	if not B then return nil end
	if pkg.class and pkg.class ~= B.PlayerClass() then return nil, "class" end
	return { slots = pkg.bars, class = B.PlayerClass(), name = "UI package" }
end

-- Whether Spookie's setup may write over this account layout: only one this character's own earlier run made and no other
-- character had up at its last logout (0.99.9, the user 2026-10-23: an alt's run with Action bars unticked wrote
-- Blizzard's bar places over the main's "SpookieUI" - Edit Mode's account layouts are every character's). The writer:
-- SpookieUIDB.setupLayouts[name] (WriteEditMode); the others' layouts: SpookieUIDB.characterUI (Setup.KeepMine).
local function OwnLayout(name)
	local me = ns.CharacterKey()
	local made = SpookieUIDB and type(SpookieUIDB.setupLayouts) == "table" and SpookieUIDB.setupLayouts[name]
	if made ~= me then return false end
	for key, entry in pairs(SpookieUIDB and type(SpookieUIDB.characterUI) == "table" and SpookieUIDB.characterUI or {}) do
		local em = key ~= me and type(entry) == "table" and type(entry.pkg) == "table" and entry.pkg.editMode
		if type(em) == "table" and em.name == name then return false end
	end
	return true
end

-- The Edit Mode step's outcome without doing it: "same", "activate", "replace", "add", "addchar" (the account's layouts
-- full: a character layout instead, 0.99.31), "full", "open", "unavailable", nil (no layout).
local function EditModeAction(em, mode)
	if type(em) ~= "table" then return nil end
	local EM = C_EditMode
	if type(EM) ~= "table" or not (EM.GetLayouts and EM.SaveLayouts and EM.SetActiveLayout and EM.ConvertStringToLayoutInfo) then return "unavailable" end
	local frame = rawget(_G, "EditModeManagerFrame")
	if type(frame) == "table" and frame.IsShown and frame:IsShown() then return "open" end
	local info = Call(EM.GetLayouts)
	if type(info) ~= "table" then return "unavailable" end
	local active = Plain(info.activeLayout, "number")
	local presets = NumPresets()
	if em.preset then return active == em.preset and "same" or "activate", em.preset end
	local layouts = type(info.layouts) == "table" and info.layouts or {}
	local accounts, characters, ours = 0, 0, nil
	for i, layout in ipairs(layouts) do
		if type(layout) == "table" then
			if layout.layoutType == AccountType() then accounts = accounts + 1 end
			if layout.layoutType == CharacterType() then characters = characters + 1 end
			-- Its name, or the numbered one WriteEditMode gives when that is taken ("SpookieUI 2", 0.99.5: a re-run with
			-- Action bars unticked made one, and every later run made another).
			local name = type(layout.layoutName) == "string" and layout.layoutName or nil
			local sameName = name ~= nil and name == em.name
			local numbered = name ~= nil and type(em.name) == "string" and name:sub(1, #em.name + 1) == em.name .. " "
				and name:sub(#em.name + 2):match("^%d$") ~= nil
			if sameName or numbered then
				local text = Plain(Call(EM.ConvertLayoutInfoToString, layout), "string")
				-- Restore: the original layout by its name. Spookie's and a copied character's (em.exact): only the very same
				-- layout; another character's layout often shares its name with a different one here (0.81.1). A layout this
				-- screen got fitted (FitLayout) is the same as the text it was fitted from.
				local fits = SpookieUIDB and type(SpookieUIDB.layoutFits) == "table" and SpookieUIDB.layoutFits[name]
				local fitted = type(fits) == "table" and fits.from == em.text and text ~= nil and fits.text == text
				if (mode == "restore" and not em.exact and sameName) or text == em.text or fitted then
					return (active == presets + i) and "same" or "activate", presets + i
				end
				-- Spookie's setup (em.reuse, 0.99.6): each set of ticked groups gives another layout text; the one an earlier
				-- run made is written over instead of adding "SpookieUI 3", "4"... until Edit Mode is full. Only this
				-- character's own (OwnLayout): another character's stays as it is and this run adds one.
				-- A character layout of that name is this character's own by its type (no other character sees it).
				if em.reuse and not ours and ((layout.layoutType == AccountType() and OwnLayout(name)) or layout.layoutType == CharacterType()) then ours = i end
			end
		end
	end
	if ours then return "replace", presets + ours end
	-- The account's 5 taken (the user, 2026-10-23: test characters' runs had made "SpookieUI", "2", "3"; the next new
	-- character got no layout and Blizzard's places, the damage meter in Blizzard's corner): this character's own.
	if accounts >= MaxLayouts() then return characters < MaxLayouts() and "addchar" or "full" end
	return "add"
end
Package.EditModeAction = EditModeAction

-- A graphics value the client says it cannot use (Blizzard's Settings panel greys these out, Graphics.lua
-- AddValidatedSettingOption / AddValidatedCVarOption): the answer is a GraphicsValidationResult, 0 = Supported.
-- A client without the check, or one that answers something else, counts as supported.
local function SystemSupported(name, value)
	local entry = SYSTEM and SYSTEM.CVARS[name]
	local check = entry and entry.check
	if not check then return true end
	local number = tonumber(value)
	if not number then return false end
	local ok, result
	if check == "setting" then
		local fn = rawget(_G, "IsGraphicsSettingValueSupported")
		if type(fn) ~= "function" then return true end
		ok, result = pcall(fn, name, number, name:find("^raidGraphics") ~= nil)
	else
		local fn = rawget(_G, "IsGraphicsCVarValueSupported")
		if type(fn) ~= "function" then return true end
		ok, result = pcall(fn, name, number)
	end
	return not (ok and type(result) == "number" and not issecretvalue(result) and result ~= 0)
end

-- The system settings that writing would change, in writing order (Data/SystemSettings.lua: the quality sliders, the
-- option rows, the fine-tuning values last): { { name, value } }, and how many were skipped as not supported. A name
-- one of SpookieUI's own options sets (SpookieUI > Performance, CVarBackup.lua) stays with that option; a name the
-- client does not have, or a value it has already, is left out.
function Package.SystemChanges(system)
	local out, skipped = {}, 0
	if type(system) ~= "table" or not SYSTEM then return out, skipped end
	local CV = ns.CVarBackup
	local owned = CV and CV.Store and CV.Store() or {}
	local names = {}
	for name in pairs(system) do names[#names + 1] = name end
	for _, name in ipairs(SYSTEM.Ordered(names)) do
		local value = system[name]
		local now = CV and CV.Read(name)
		if now ~= nil and owned[name] == nil and not CV.Same(now, value) then
			if SystemSupported(name, value) then out[#out + 1] = { name, value } else skipped = skipped + 1 end
		end
	end
	return out, skipped
end

-- What applying the parts of a package would change: { cvars, macrosNew, macrosEdit, slots, keys, layout, barsSkipped,
-- cdm = CooldownManager.lua Plan's word, system }.
-- Read only (the self-test's dry run and the restore popup's notes).
function Package.Plan(pkg, parts, mode)
	parts = parts or {}
	local out = { cvars = 0, macrosNew = 0, macrosEdit = 0, slots = 0, keys = 0 }
	if type(pkg) ~= "table" then return out end
	if parts.cvars and pkg.cvars then
		local CV = ns.CVarBackup
		for name, value in pairs(pkg.cvars) do
			local now = CV and CV.Read(name)
			if now ~= nil and not (CV.Same and CV.Same(now, value)) then out.cvars = out.cvars + 1 end
		end
	end
	if parts.macros and pkg.macros and ns.BarSets then
		local have = ns.BarSets.Macros()
		for _, scope in ipairs({ "account", "char" }) do
			for _, m in ipairs(pkg.macros[scope] or {}) do
				local index, exact = ns.BarSets.FindMacro(m.n, m.b, have)
				if not (index and exact) then
					local named = 0
					for _, h in ipairs(have) do if h.name == m.n and h.character == (scope == "char") then named = named + 1 end end
					if named == 1 and mode == "restore" then out.macrosEdit = out.macrosEdit + 1 else out.macrosNew = out.macrosNew + 1 end
				end
			end
		end
	end
	if parts.bars then
		local set, why = BarSet(pkg)
		if set then
			local ok, plan = pcall(ns.BarSets.Plan, set, { empty = mode == "restore" and "clear" or "mine", unlearned = "skip", exact = mode == "restore" })
			if ok and type(plan) == "table" then out.slots = plan.changes or 0 end
		elseif why then
			out.barsSkipped = why
		end
	end
	if parts.bindings and pkg.bindings then
		local now = CurrentBindings()
		for command, keys in pairs(pkg.bindings.keys) do
			if not SameKeys(now[command], keys) then out.keys = out.keys + 1 end
		end
		if mode == "restore" then
			for command in pairs(Package.ReadBindings().keys) do if not pkg.bindings.keys[command] then out.keys = out.keys + 1 end end
		end
	end
	if parts.editMode and pkg.editMode then out.layout = EditModeAction(pkg.editMode, mode) end
	if parts.editMode and pkg.showBars then
		local now = Package.ReadBarToggles()
		for i = 1, 7 do if now and now[i] ~= pkg.showBars[i] then out.showBars = true end end
	end
	if parts.cdm and pkg.cdm and ns.CDM then out.cdm = (ns.CDM.Plan(pkg.cdm, mode)) end
	if parts.system and pkg.system then out.system = #Package.SystemChanges(pkg.system) end
	return out
end

--------------------------------------------------------------------------------
-- Writing (inside the player's click only; the interface reloads in the same click)
--------------------------------------------------------------------------------

-- Why applying cannot run now: "combat", "cursor", nil.
function Package.Blocked()
	if InCombatLockdown() then return "combat" end
	if GetCursorInfo() then return "cursor" end
	return nil
end
Package.REASONS = {
	combat = "After combat",
	cursor = "Put down what the cursor holds first",
}

-- The reload after the writes (the harness and the self-test count it instead).
-- A write before it can use up the click's right to reload: Copy changes was blocked (taint log 2026-10-10, Reload()
-- from Package.lua with the click on the stack). When the interface is still here a moment later, one more click on a
-- button that only reloads finishes it; the writes are already done. 0.99.89 (the user, 2026-11-11): no "Later" beside
-- it, so the notice is owed until the reload like the one after a bar set (UI/Setup.lua Setup.Notice) - with Later
-- pressed the settings were written while the screen still showed part of the old ones, and nothing asked again.
-- 0.99.185: no ReloadUI in that click any more, as Bars.Reload since 2026-11-05. It was always refused (126 bridge
-- report files since 2026-10-10 hold ADDON_ACTION_BLOCKED Reload() from Package.Reload - Use, Load, a follower's Copy;
-- none a reload that went through) and only put the error in BugSack (the user, 2026-11-21: "..." after
-- Copy on a follower). The notice comes at once; its button is the secure /reload.
function Package.Reload()
	Package.reloads = (Package.reloads or 0) + 1
	if not (ns.Setup and ns.Setup.Notice) then ReloadUI() return end
	ns.Setup.Notice({
		title = "One click to finish",
		text = "Settings written. Reload to finish.",
		button = "Reload", reload = true,
		onButton = function() ReloadUI() end, -- under the secure /reload button; only reached where it is missing
	})
end

-- Package.stats: what the writes did and how often the keys were read, for the harness (nothing reads it in the game).
Package.stats = { cvars = 0, macrosMade = 0, macrosEdited = 0, binds = 0, saves = 0, layoutSaves = 0, layoutActivations = 0, bindingReads = 0, system = 0 }

-- The CVars Blizzard's options show negated (setting:NegateBoolean(), read 2026-11-23 in Blizzard_SettingsDefinitions_*:
-- Sticky Targeting is deselectOnClick). The Settings panel hears the CVAR_UPDATE an addon's write fires
-- (SettingsPanelMixin:OnCVarChanged) and, through the negation, writes the opposite back inside that call: on Bot the
-- import's deselectOnClick 1 read 0 at once.
local NEGATED = { deselectOnClick = true, DisableAdvancedFlyingFullScreenEffects = true, DisableAdvancedFlyingVelocityVFX = true }

local function WriteCVars(cvars)
	local count = 0
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	local CV = ns.CVarBackup
	for name, value in pairs(cvars or {}) do
		local now = CV and CV.Read(name)
		-- A negated one (Sticky Targeting = deselectOnClick, Blizzard_Setting.lua NegateBoolean) through Blizzard's own
		-- setting: a plain SetCVar bounced back to the old value on Forever (report 2026-11-25 17:44: "cvar
		-- deselectOnClick = 0" twice after writing "1"). The setting's value is the opposite of the CVar's.
		local viaSetting = false
		-- Blizzard's own swing timer is never turned off by a package: a player who has it on keeps it (the user
		-- 2026-11-25); one who has it off is left as is either way.
		if name == "showSwingTimer" and value == "0" then now = nil end
		if now ~= nil and NEGATED[name] and (value == "0" or value == "1") and not CV.Same(now, value)
			and Settings and Settings.GetSetting and Settings.SetValue then
			local okGet, setting = pcall(Settings.GetSetting, name)
			if okGet and setting and pcall(Settings.SetValue, name, value == "0") and CV.Read(name) == value then
				viaSetting = true
				count = count + 1
				Package.stats.cvars = Package.stats.cvars + 1
			end
		end
		if viaSetting then
			-- done
		elseif now ~= nil and not CV.Same(now, value) and pcall(set, name, value) then
			-- A negated one that bounced to the opposite: written as that opposite once, which the panel turns into ours.
			if NEGATED[name] and (value == "0" or value == "1") and CV.Read(name) == (value == "1" and "0" or "1") then
				pcall(set, name, value == "1" and "0" or "1")
			end
			count = count + 1
			Package.stats.cvars = Package.stats.cvars + 1
		end
	end
	return count
end
Package.WriteCVars = WriteCVars -- docs/harness/emsettings.lua

-- System settings in Package.SystemChanges' order (out of combat: ApplyAndReload refuses before). Returns how many were
-- written, how many skipped as not supported, and whether one takes effect only when the graphics restart.
local function WriteSystem(system)
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	local changes, skipped = Package.SystemChanges(system)
	local count, gx = 0, false
	for _, change in ipairs(changes) do
		if pcall(set, change[1], change[2]) then
			count = count + 1
			Package.stats.system = Package.stats.system + 1
			if SYSTEM.CVARS[change[1]].gx then gx = true end
		end
	end
	return count, skipped, gx
end

-- The macros of a package: one with the same name and body is there already; restore edits the one macro of that name
-- in its scope when the body differs; Spookie's edits a same-name macro only when a package made it; anything else is
-- created when its scope has room. None is ever deleted. Returns made, edited, full.
local function WriteMacros(list, perCharacter, mode)
	local B = ns.BarSets
	if not (B and type(list) == "table") then return 0, 0, 0 end
	local maxAccount, maxCharacter = MacroLimits()
	local made, edited, full = 0, 0, 0
	SpookieUIDB.packageMacros = type(SpookieUIDB.packageMacros) == "table" and SpookieUIDB.packageMacros or {}
	local ours = SpookieUIDB.packageMacros
	for _, m in ipairs(list) do
		local have = B.Macros() -- read again: making one moves the others
		local index, exact = B.FindMacro(m.n, m.b, have)
		if not (index and exact) then
			local named
			local count = 0
			for _, h in ipairs(have) do
				if h.name == m.n and h.character == perCharacter then named, count = h, count + 1 end
			end
			local editable = count == 1 and (mode == "restore" or ours[m.n] == true)
			if editable then
				-- The only macro of that name in its scope: its body (and icon) put back.
				if Call(EditMacro, named.index, nil, m.i, m.b) then -- taint: macro write, reload follows (Package.ApplyAndReload)
					edited = edited + 1
					Package.stats.macrosEdited = Package.stats.macrosEdited + 1
				end
			else
				local numAccount, numCharacter = Call(GetNumMacros)
				numAccount, numCharacter = Plain(numAccount, "number") or 0, Plain(numCharacter, "number") or 0
				local room
				if perCharacter then room = numCharacter < maxCharacter
				else room = (maxAccount - numAccount) > (mode == "restore" and 0 or ACCOUNT_RESERVE) end
				if room then
					local newIndex = Plain(Call(CreateMacro, m.n ~= "" and m.n or " ", m.i or 134400, m.b, perCharacter), "number") -- taint: macro write, reload follows (Package.ApplyAndReload)
					if newIndex then
						made = made + 1
						Package.stats.macrosMade = Package.stats.macrosMade + 1
						if mode ~= "restore" then ours[m.n] = true end
					end
				else
					full = full + 1
				end
			end
		end
	end
	return made, edited, full
end

-- Spookie's: only the macros its bars use (by name and body), from the package's own list or the bar entry itself.
local function BarMacros(pkg)
	local account, char, seen = {}, {}, {}
	for _, entry in pairs(pkg.bars or {}) do
		if type(entry) == "table" and entry.k == "macro" and not (ns.BarSets.SmartKind and ns.BarSets.SmartKind(entry.b)) then
			local key = tostring(entry.n) .. "\0" .. tostring(entry.b)
			if not seen[key] then
				seen[key] = true
				local into = entry.s == "acct" and account or char
				into[#into + 1] = { n = entry.n, i = entry.i, b = entry.b }
			end
		end
	end
	return account, char
end

-- Keys: restore puts back exactly the package's keys - a command not in it loses its key, but only a command a
-- snapshot would have kept (Package.ReadBindings: a valid name, valid keys, within the 600 cap); one a snapshot leaves out
-- keeps its keys. Spookie's sets only the package's commands. One SaveBindings. Returns the number of commands changed.
local function WriteBindings(bindings, mode)
	if type(bindings) ~= "table" or type(bindings.keys) ~= "table" then return 0 end
	local now = CurrentBindings()
	local changed = 0
	local touched = {}
	if mode == "restore" then
		local kept = Package.ReadBindings().keys
		for command, keys in pairs(now) do
			if kept[command] and not bindings.keys[command] then
				for _, key in ipairs(keys) do Call(SetBinding, key) end -- reload follows (Package.ApplyAndReload)
				touched[command] = true
			end
		end
	end
	for command, keys in pairs(bindings.keys) do
		if not SameKeys(now[command], keys) then
			local want = {}
			for _, key in ipairs(keys) do want[key] = true end
			for _, key in ipairs(now[command] or {}) do
				if not want[key] then Call(SetBinding, key) end -- reload follows (Package.ApplyAndReload)
			end
			for _, key in ipairs(keys) do Call(SetBinding, key, command) end -- reload follows (Package.ApplyAndReload)
			touched[command] = true
		end
	end
	for _ in pairs(touched) do changed = changed + 1 end
	Package.stats.binds = Package.stats.binds + changed
	if changed > 0 then
		Package.KeysChanged()
		local set = Plain(Call(GetCurrentBindingSet), "number") or 1
		-- A restore puts back the binding set too (account-wide or per character); Spookie's keeps the player's.
		if mode == "restore" and (bindings.set == 1 or bindings.set == 2) then set = bindings.set end
		Call(SaveBindings, set)
		Package.stats.saves = Package.stats.saves + 1
	end
	return changed
end

-- Another screen's layout (0.99.1; a friend's 21:9 2560x1071 against Spookie's 16:9 2560x1440): Edit Mode keeps a
-- dragged frame at TOPLEFT of UIParent with its whole distance from the left edge (Spookie's damage meter TOPLEFT
-- 1475, bags 1478, micro menu 1767 of a 2069 wide UIParent), so on a wider screen everything right of the middle slid
-- toward it (the damage meter landed beside the action bars). The package keeps the size it was made on (ReadEditMode:
-- width, height, in UIParent units); a layout added on another size first moves each frame anchored to UIParent to
-- the nearest of its edges or its middle, per axis, as it lay on the maker's screen: its own point stays, only the
-- side of UIParent it is measured from changes. A frame in its default place, or anchored to another frame, is left.
local H_PART = { TOPLEFT = "LEFT", LEFT = "LEFT", BOTTOMLEFT = "LEFT", TOPRIGHT = "RIGHT", RIGHT = "RIGHT", BOTTOMRIGHT = "RIGHT" }
local V_PART = { TOPLEFT = "TOP", TOP = "TOP", TOPRIGHT = "TOP", BOTTOMLEFT = "BOTTOM", BOTTOM = "BOTTOM", BOTTOMRIGHT = "BOTTOM" }
local SHARE = { LEFT = 0, BOTTOM = 0, RIGHT = 1, TOP = 1 } -- where on its side a part lies; the middle 0.5
local FIT_MIN_CHANGE = 1 -- a size within one unit of the maker's is the same screen

local function Share(part) return SHARE[part] or 0.5 end
local function JoinPoint(v, h)
	if v and h then return v .. h end
	return v or h or "CENTER"
end

-- One axis: where the anchor lies on the maker's screen (size from), the frame's extent along it (length; 0 when not
-- known), and the nearest side. Returns the new part of the relative point (nil = the middle) and the offset from it.
local function FitAxis(relPart, ownPart, offset, from, length, low, high)
	local at = Share(relPart) * from + offset
	local start = at - Share(ownPart) * length
	local toLow, toHigh = start, from - (start + length)
	local toMiddle = math.abs(start + length / 2 - from / 2)
	local part = nil
	if toLow < toMiddle and toLow <= toHigh then part = low elseif toHigh < toMiddle then part = high end
	return part, at - Share(part) * from
end

-- The live size of a system's frame in UIParent units (0, 0 when it is not there): only to tell which side is nearest.
local function SystemSize(system, index)
	local manager = rawget(_G, "EditModeManagerFrame")
	if type(manager) ~= "table" or type(manager.GetRegisteredSystemFrame) ~= "function" then return 0, 0 end
	local ok, frame = pcall(manager.GetRegisteredSystemFrame, manager, system, index)
	if not ok or type(frame) ~= "table" or type(frame.GetWidth) ~= "function" then return 0, 0 end
	local scale = Plain(Call(frame.GetScale, frame), "number") or 1
	return (Plain(Call(frame.GetWidth, frame), "number") or 0) * scale, (Plain(Call(frame.GetHeight, frame), "number") or 0) * scale
end

local function FitAnchor(anchor, fromW, fromH, w, h)
	if type(anchor) ~= "table" or anchor.relativeTo ~= "UIParent" then return false end
	local point, rel = anchor.point, anchor.relativePoint
	local x, y = Plain(anchor.offsetX, "number"), Plain(anchor.offsetY, "number")
	if type(point) ~= "string" or type(rel) ~= "string" or not (x and y) then return false end
	local hPart, newX = FitAxis(H_PART[rel], H_PART[point], x, fromW, w, "LEFT", "RIGHT")
	local vPart, newY = FitAxis(V_PART[rel], V_PART[point], y, fromH, h, "BOTTOM", "TOP")
	anchor.relativePoint, anchor.offsetX, anchor.offsetY = JoinPoint(vPart, hPart), newX, newY
	return true
end

-- The same rule for a frame placed by its own anchor (0.99.5, UI/MoveMode.lua FitPlaces: SpookieUI's threat meter kept
-- its offset from the screen's centre while the damage meter beside it went to the right edge, and they overlapped on a
-- friend's 21:9 screen). One axis: how far the frame moves on a screen of size to, its anchor kept.
function Package.FitShift(relPart, ownPart, offset, from, to, length)
	-- LEFT / RIGHT stand for either axis's low and high side: only their share (0, 1) counts here.
	local part, newOffset = FitAxis(relPart, ownPart, offset, from, length or 0, "LEFT", "RIGHT")
	return (Share(part) * to + newOffset) - (Share(relPart) * to + offset)
end
Package.H_PART, Package.V_PART = H_PART, V_PART

-- layout: a C_EditMode layout table (changed in place). Returns how many frames were measured from another side.
function Package.FitLayout(layout, fromW, fromH, toW, toH)
	if type(layout) ~= "table" or type(layout.systems) ~= "table" then return 0 end
	if not (Plain(fromW, "number") and Plain(fromH, "number") and fromW > 0 and fromH > 0) then return 0 end
	if math.abs(fromW - toW) < FIT_MIN_CHANGE and math.abs(fromH - toH) < FIT_MIN_CHANGE then return 0 end
	local moved = 0
	for _, system in ipairs(layout.systems) do
		if type(system) == "table" and not system.isInDefaultPosition then
			local w, h = SystemSize(system.system, system.systemIndex)
			local before = type(system.anchorInfo) == "table" and system.anchorInfo.relativePoint
			if FitAnchor(system.anchorInfo, fromW, fromH, w, h) and system.anchorInfo.relativePoint ~= before then moved = moved + 1 end
			FitAnchor(system.anchorInfo2, fromW, fromH, w, h)
		end
	end
	return moved
end

-- The bar cluster (0.99.5, the user: a friend left Spookie's action bars out and still got them moved): Forever's
-- bottom stack, the parts that hang together (Blizzard_EditMode/Camelot: the main bar on the micro menu, the bags beside
-- it, EditModeUtil.GetBottomActionBars): every action bar, the XP and reputation bars, the micro menu, the bags, the
-- end caps, the vehicle exit and the totem bar. Since 0.99.6 each setup group has its list (Data/SetupGroups.lua).
local BAR_CLUSTER = ns.Data.SetupGroups.editMode.bars

-- Blizzard's default layout (C_EditMode.GetEditModeDefaultLayout, the preset a new character has; Modern without it).
local function DefaultPreset()
	local manager = rawget(_G, "EditModePresetLayoutManager")
	if type(manager) ~= "table" or type(manager.GetCopyOfPresetLayouts) ~= "function" then return nil end
	local ok, presets = pcall(manager.GetCopyOfPresetLayouts, manager)
	if not ok or type(presets) ~= "table" then return nil end
	local want = C_EditMode and C_EditMode.GetEditModeDefaultLayout and Plain(Call(C_EditMode.GetEditModeDefaultLayout), "number")
	for _, preset in ipairs(presets) do
		if type(preset) == "table" and want and preset.layoutIndex == want then return preset end
	end
	return type(presets[1]) == "table" and presets[1] or nil
end

-- The layout of a package with the named Edit Mode systems (Enum.EditModeSystem keys) where Blizzard's default layout
-- has them (place and settings: icon size, rows), everything else as the package has it. Returns a new em ({ name,
-- text, width, height }), or nil and "unreadable" / "same" (nothing to change).
function Package.DefaultSystems(em, names)
	if type(em) ~= "table" or type(em.text) ~= "string" then return nil, "unreadable" end
	local EM = C_EditMode
	if type(EM) ~= "table" or not (EM.ConvertStringToLayoutInfo and EM.ConvertLayoutInfoToString) or type(Enum) ~= "table" or type(Enum.EditModeSystem) ~= "table" then return nil, "unreadable" end
	local ok, layout = pcall(EM.ConvertStringToLayoutInfo, em.text)
	if not ok or type(layout) ~= "table" or type(layout.systems) ~= "table" then return nil, "unreadable" end
	local preset = DefaultPreset()
	if not (preset and type(preset.systems) == "table") then return nil, "unreadable" end
	local cluster = {}
	for _, name in ipairs(type(names) == "table" and names or {}) do
		local system = Enum.EditModeSystem[name]
		if system ~= nil then cluster[system] = true end
	end
	local defaults = {}
	for _, s in ipairs(preset.systems) do
		if type(s) == "table" and cluster[s.system] then defaults[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)] = s end
	end
	local swapped = 0
	for i, s in ipairs(layout.systems) do
		local default = type(s) == "table" and defaults[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)]
		if default then
			layout.systems[i] = Copy(default)
			swapped = swapped + 1
		end
	end
	if swapped == 0 then return nil, "same" end
	local text = Plain(Call(EM.ConvertLayoutInfoToString, layout), "string")
	if not text then return nil, "unreadable" end
	if text == em.text then return nil, "same" end
	local out = Copy(em)
	out.text = text
	return out
end
-- The bar cluster alone (0.99.5).
function Package.DefaultBars(em) return Package.DefaultSystems(em, BAR_CLUSTER) end

-- A package layout's systems as a layout table: from its text, or a copy of the Blizzard preset it names (em.preset:
-- the index ReadEditMode gives, Modern / Classic / Gamepad); nil when unreadable.
local function LayoutOf(em)
	local EM = C_EditMode
	if type(em) ~= "table" or type(EM) ~= "table" then return nil end
	if type(em.text) == "string" and EM.ConvertStringToLayoutInfo then
		local ok, layout = pcall(EM.ConvertStringToLayoutInfo, em.text)
		return ok and type(layout) == "table" and type(layout.systems) == "table" and layout or nil
	end
	if type(em.preset) == "number" then
		local manager = rawget(_G, "EditModePresetLayoutManager")
		if type(manager) ~= "table" or type(manager.GetCopyOfPresetLayouts) ~= "function" then return nil end
		local ok, presets = pcall(manager.GetCopyOfPresetLayouts, manager)
		local layout = ok and type(presets) == "table" and presets[em.preset] or nil
		return type(layout) == "table" and type(layout.systems) == "table" and Copy(layout) or nil
	end
end

-- The layout em with the named Edit Mode systems as `from` has them (place and settings), everything else as em has
-- it: Original UI's restore with parts unticked, whose systems stay where they are now (0.99.18). A preset em comes
-- back as a layout of its own named "Original UI". Returns a new em, or nil and "unreadable" / "same".
function Package.SystemsFrom(em, from, names)
	local EM = C_EditMode
	if type(EM) ~= "table" or not EM.ConvertLayoutInfoToString or type(Enum) ~= "table" or type(Enum.EditModeSystem) ~= "table" then return nil, "unreadable" end
	local layout, source = LayoutOf(em), LayoutOf(from)
	if not (layout and source) then return nil, "unreadable" end
	local wanted = {}
	for _, name in ipairs(type(names) == "table" and names or {}) do
		local system = Enum.EditModeSystem[name]
		if system ~= nil then wanted[system] = true end
	end
	local theirs = {}
	for _, s in ipairs(source.systems) do
		if type(s) == "table" and wanted[s.system] then theirs[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)] = s end
	end
	local swapped = 0
	for i, s in ipairs(layout.systems) do
		local other = type(s) == "table" and theirs[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)]
		if other then
			layout.systems[i] = Copy(other)
			swapped = swapped + 1
		end
	end
	if swapped == 0 and not em.preset then return nil, "same" end
	local text = Plain(Call(EM.ConvertLayoutInfoToString, layout), "string")
	if not text then return nil, "unreadable" end
	if text == em.text then return nil, "same" end
	-- A layout of its own (review 0.99.18: under Original UI's name the restore only switched to that layout, the mix
	-- thrown away): exact, so no same-named layout stands in for it, and written over by the next partial restore.
	local out = Copy(em)
	out.preset, out.text = nil, text
	out.name, out.exact, out.reuse = "Your old UI", true, true
	return out
end

-- Edit Mode settings only (CheckEmSettings): the player's active layout with the named frames' settings as `from` has
-- them - every place, every other frame and every setting `from` does not name stay as they are. A saved layout is
-- written over in place; a preset (Modern, Classic: Blizzard's, not editable) is saved as a copy of itself with the
-- change, an account layout named "<preset> (Spookie)", and made active. Through C_EditMode alone, inside the click,
-- reload after (Package.ApplyAndReload). Returns "edited" / "added" (and the layout's name), "same", or why not
-- ("unavailable", "open", "full", "failed").
local function WriteEmSettings(data)
	local EM = C_EditMode
	if type(EM) ~= "table" or not (EM.GetLayouts and EM.SaveLayouts and EM.SetActiveLayout and EM.ConvertStringToLayoutInfo) then return "unavailable" end
	local frame = rawget(_G, "EditModeManagerFrame")
	if type(frame) == "table" and frame.IsShown and frame:IsShown() then return "open" end
	-- data.info: the layout as a table (Quality of life's meter). Report 20261129-201349 + the player's /run: the live
	-- layout held width 107 at TOP while this said "same" - the meter's values from the text round trip came back empty.
	local okFrom, from
	if type(data.info) == "table" then
		okFrom, from = true, data.info
	else
		okFrom, from = pcall(EM.ConvertStringToLayoutInfo, data.from)
	end
	local info = Call(EM.GetLayouts)
	if not okFrom or type(from) ~= "table" or type(from.systems) ~= "table" or type(info) ~= "table" then return "unavailable" end
	local active = Plain(info.activeLayout, "number")
	local presets = NumPresets()
	local manager = rawget(_G, "EditModePresetLayoutManager")
	local presetCopy = type(manager) == "table" and type(manager.GetCopyOfPresetLayouts) == "function" and Call(manager.GetCopyOfPresetLayouts, manager) or nil
	-- Saved the way Blizzard's SaveLayouts does (presets first): without all of them the list would be saved shifted.
	if not active or type(presetCopy) ~= "table" or #presetCopy ~= presets then return "failed" end
	local saved = {}
	for _, l in ipairs(type(info.layouts) == "table" and info.layouts or {}) do saved[#saved + 1] = l end
	local layout = active > presets and saved[active - presets] or (active >= 1 and Copy(presetCopy[active])) or nil
	if type(layout) ~= "table" or type(layout.systems) ~= "table" then return "failed" end
	-- The values to take: setting -> value per frame of `from`; with p (0.99.224) its place too.
	local wanted, places = {}, {}
	for _, w in ipairs(data.systems) do
		for _, s in ipairs(from.systems) do
			if type(s) == "table" and s.system == w.s and (w.i == nil or (s.systemIndex or 0) == w.i) and type(s.settings) == "table" then
				local values = {}
				for _, entry in ipairs(s.settings) do
					if type(entry) == "table" and Plain(entry.setting, "number") and Plain(entry.value, "number") then values[entry.setting] = entry.value end
				end
				wanted[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)] = values
				if w.p and type(s.anchorInfo) == "table" then places[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)] = s end
			end
		end
	end
	local changed = 0
	for _, s in ipairs(layout.systems) do
		local values = type(s) == "table" and wanted[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)]
		if values then
			s.settings = type(s.settings) == "table" and s.settings or {}
			local seen = {}
			for _, entry in ipairs(s.settings) do
				if type(entry) == "table" and values[entry.setting] ~= nil then
					seen[entry.setting] = true
					if entry.value ~= values[entry.setting] then entry.value = values[entry.setting] changed = changed + 1 end
				end
			end
			for setting, value in pairs(values) do
				if not seen[setting] then s.settings[#s.settings + 1] = { setting = setting, value = value } changed = changed + 1 end
			end
		end
	end
	for _, s in ipairs(layout.systems) do
		local place = type(s) == "table" and places[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)]
		if place and not (ns.Same(s.anchorInfo, place.anchorInfo) and s.isInDefaultPosition == place.isInDefaultPosition) then
			s.anchorInfo, s.anchorInfo2 = Copy(place.anchorInfo), place.anchorInfo2 and Copy(place.anchorInfo2) or nil
			s.isInDefaultPosition = place.isInDefaultPosition and true or false
			changed = changed + 1
		end
	end
	if changed == 0 then
		-- Nothing wanted, or nothing of it in the layout: not "same" (report 20261129-195919 said "same" with the meter
		-- elsewhere), so the setup's chat line tells the two apart.
		local any, met = next(wanted) ~= nil, false
		for _, s in ipairs(layout.systems) do
			if type(s) == "table" and wanted[tostring(s.system) .. ":" .. tostring(s.systemIndex or 0)] then met = true end
		end
		if not any then return "nowanted" end
		if not met then return "nomatch" end
		return "same"
	end
	local position, name
	if active > presets then
		position, name = active - presets, layout.layoutName
	else
		-- A preset: a copy of it as an account layout, after the last account layout (EditModeManager.lua MakeNewLayout).
		local accounts, taken = 0, {}
		for _, l in ipairs(saved) do
			if type(l) == "table" then
				if l.layoutType == AccountType() then accounts = accounts + 1 end
				if type(l.layoutName) == "string" then taken[l.layoutName] = true end
			end
		end
		if accounts >= MaxLayouts() then return "full" end
		local base = (type(layout.layoutName) == "string" and layout.layoutName ~= "" and layout.layoutName or "Layout"):sub(1, MAX_LAYOUT_NAME - 10) .. " (Spookie)"
		name = base
		for i = 2, 9 do
			if not taken[name] then break end
			name = base:sub(1, MAX_LAYOUT_NAME - 2) .. " " .. i
		end
		if taken[name] then return "full" end
		layout.layoutName, layout.layoutType = name, AccountType()
		position = 1
		for i, l in ipairs(saved) do if type(l) == "table" and l.layoutType == AccountType() then position = i + 1 end end
		table.insert(saved, position, layout)
	end
	local list = {}
	for _, l in ipairs(presetCopy) do list[#list + 1] = l end
	for _, l in ipairs(saved) do list[#list + 1] = l end
	if not pcall(EM.SaveLayouts, { layouts = list, activeLayout = presets + position }) then return "failed" end -- reload follows (Package.ApplyAndReload)
	Package.stats.layoutSaves = Package.stats.layoutSaves + 1
	pcall(EM.SetActiveLayout, presets + position) -- reload follows (Package.ApplyAndReload)
	return active > presets and "edited" or "added", name
end
Package.WriteEmSettings = WriteEmSettings -- docs/harness/emsettings.lua

-- The Edit Mode layout through C_EditMode alone (never Blizzard's Edit Mode window): an existing layout or preset made
-- active, or the package's layout added as an account layout ("Spookie", "Spookie 2" when the name is taken by another
-- one) and made active. Returns the outcome (Package.EditModeAction's words, "added" / "activated", or "failed").
local function WriteEditMode(em, mode)
	local action, index = EditModeAction(em, mode)
	if action == "same" then return "same" end
	if action == "activate" then
		if not pcall(C_EditMode.SetActiveLayout, index) then return "failed" end -- reload follows (Package.ApplyAndReload)
		Package.stats.layoutActivations = Package.stats.layoutActivations + 1
		return "activated"
	end
	if action ~= "add" and action ~= "addchar" and action ~= "replace" then return action or "failed" end
	local EM = C_EditMode
	local info = Call(EM.GetLayouts)
	local okConvert, layout = pcall(EM.ConvertStringToLayoutInfo, em.text)
	if type(info) ~= "table" or not okConvert or type(layout) ~= "table" then return "failed" end
	local saved = {}
	for _, l in ipairs(type(info.layouts) == "table" and info.layouts or {}) do saved[#saved + 1] = l end
	-- Replace: the earlier run's layout, under its own name, in its place. Add: a free name, the package's, else
	-- "<name> 2", "<name> 3"...
	local replaced = action == "replace" and saved[index - NumPresets()] or nil
	if action == "replace" and not (type(replaced) == "table" and type(replaced.layoutName) == "string") then return "failed" end
	local name = replaced and replaced.layoutName or em.name
	if not replaced then
		local taken = {}
		for _, l in ipairs(saved) do if type(l) == "table" and type(l.layoutName) == "string" then taken[l.layoutName] = true end end
		for i = 2, 9 do
			if not taken[name] then break end
			name = (em.name:sub(1, MAX_LAYOUT_NAME - 2)) .. " " .. i
		end
		if taken[name] then return "failed" end
	end
	layout.layoutName = name
	layout.layoutType = replaced and replaced.layoutType or (action == "addchar" and CharacterType() or AccountType())
	local toW, toH = Plain(Call(UIParent.GetWidth, UIParent), "number"), Plain(Call(UIParent.GetHeight, UIParent), "number")
	if toW and toH and Package.FitLayout(layout, em.width, em.height, toW, toH) > 0 then
		-- What it was fitted from, so the next Start finds it the same (EditModeAction).
		local fitted = Plain(Call(EM.ConvertLayoutInfoToString, layout), "string")
		SpookieUIDB.layoutFits = type(SpookieUIDB.layoutFits) == "table" and SpookieUIDB.layoutFits or {}
		SpookieUIDB.layoutFits[name] = fitted and { from = em.text, text = fitted } or nil
	end
	-- Account layouts come before character ones (EditModeManager.lua MakeNewLayout): after the last account layout.
	local position = 1
	if replaced then
		position = index - NumPresets()
		saved[position] = layout
	elseif action == "addchar" then
		position = #saved + 1 -- character layouts come last
		saved[position] = layout
	else
		for i, l in ipairs(saved) do if type(l) == "table" and l.layoutType == AccountType() then position = i + 1 end end
		table.insert(saved, position, layout)
	end
	local presets = NumPresets()
	-- Saved the way Blizzard's own SaveLayouts does: the presets first (EditModeManager.lua UpdateLayoutInfo), then ours.
	local list = {}
	local manager = rawget(_G, "EditModePresetLayoutManager")
	local presetCopy = type(manager) == "table" and type(manager.GetCopyOfPresetLayouts) == "function" and Call(manager.GetCopyOfPresetLayouts, manager) or nil
	-- Without Blizzard's presets (or not as many as the index counts) the list would be saved shifted and another layout
	-- would become active: nothing is written.
	if type(presetCopy) ~= "table" or #presetCopy ~= presets then return "failed" end
	for _, l in ipairs(presetCopy) do list[#list + 1] = l end
	for _, l in ipairs(saved) do list[#list + 1] = l end
	local okSave = pcall(EM.SaveLayouts, { layouts = list, activeLayout = presets + position }) -- reload follows (Package.ApplyAndReload)
	if not okSave then return "failed" end
	Package.stats.layoutSaves = Package.stats.layoutSaves + 1
	if em.reuse then
		-- Spookie's setup made it here: a later run of this character may write over it (OwnLayout).
		SpookieUIDB.setupLayouts = type(SpookieUIDB.setupLayouts) == "table" and SpookieUIDB.setupLayouts or {}
		SpookieUIDB.setupLayouts[name] = ns.CharacterKey()
	end
	pcall(EM.SetActiveLayout, presets + position) -- reload follows (Package.ApplyAndReload)
	Package.stats.layoutActivations = Package.stats.layoutActivations + 1
	return replaced and "replaced" or "added", name
end

-- Everything of the package outside SpookieUI's settings, in the spec's order: game settings, system settings, macros,
-- bars, keys, the Edit Mode layout. Only Package.ApplyAndReload calls it (reload follows). parts: which to write. mode: "spookie"
-- (Spookie's setup, an imported package) or "restore" (Original UI, Before restore).
local function WriteOutside(pkg, parts, mode)
	local result = { cvars = 0, macrosMade = 0, macrosEdited = 0, macrosFull = 0, slots = 0, slotsFailed = 0, keys = 0, system = 0 }
	if parts.cvars and pkg.cvars then result.cvars = WriteCVars(pkg.cvars) end
	if parts.system and pkg.system then result.system, result.systemSkipped, result.gxRestart = WriteSystem(pkg.system) end
	if parts.macros and ns.BarSets then
		local account, char
		if mode == "restore" then
			account, char = pkg.macros and pkg.macros.account, pkg.macros and pkg.macros.char
		else
			account, char = BarMacros(pkg)
		end
		for _, scope in ipairs({ { account, false }, { char, true } }) do
			local made, edited, full = WriteMacros(scope[1], scope[2], mode)
			result.macrosMade, result.macrosEdited, result.macrosFull = result.macrosMade + made, result.macrosEdited + edited, result.macrosFull + full
		end
	end
	if parts.bars then
		local set, why = BarSet(pkg)
		if set then
			local opts = { empty = mode == "restore" and "clear" or "mine", unlearned = "skip", exact = mode == "restore" }
			local ok, plan, placed, failed, made = pcall(ns.BarSets.WriteSet, set, opts) -- reload follows (Package.ApplyAndReload)
			if ok then
				result.slots, result.slotsFailed = placed or 0, failed or 0
				result.macrosMade = result.macrosMade + (made or 0)
				result.plan = plan
			end
			ClearCursor()
		elseif why then
			result.barsSkipped = why
		end
	end
	if parts.bindings and pkg.bindings then result.keys = WriteBindings(pkg.bindings, mode) end
	if parts.editMode and pkg.editMode then result.layout, result.layoutName = WriteEditMode(pkg.editMode, mode) end
	-- Edit Mode settings only: after a whole layout (when both come, the settings land on the layout just made active)
	if parts.emSettings and pkg.emSettings then result.emSettings, result.emName = WriteEmSettings(pkg.emSettings) end
	-- Which action bars show: per character, so a copy or a restore puts them as they were (reload follows).
	if parts.editMode and pkg.showBars and type(SetActionBarToggles) == "function" then
		local now, differs = Package.ReadBarToggles(), false
		for i = 1, 7 do if not now or now[i] ~= pkg.showBars[i] then differs = true end end
		if differs and pcall(SetActionBarToggles, unpack(pkg.showBars, 1, 7)) then result.showBars = true end
	end
	-- The chat windows' font sizes: per character too; the chat frames take them at the reload.
	if parts.editMode and pkg.chatSizes and type(SetChatWindowSize) == "function" then
		-- The window itself too: the stored size alone did not reach it (report 2026-10-10: stored 14, the alt's chat
		-- still drew 18). FCF_SetChatWindowFontSize is what the chat menu's Font Size runs: the frame's font and the
		-- stored size in one (FloatingChatFrame.lua:1185).
		local now = Package.ReadChatSizes() or {}
		for i, size in pairs(pkg.chatSizes) do
			local frame = _G["ChatFrame" .. i]
			local drawn
			if type(frame) == "table" and frame.GetFont then
				local ok, _, height = pcall(frame.GetFont, frame)
				if ok and type(height) == "number" and not issecretvalue(height) then drawn = math.floor(height + 0.5) end
			end
			if type(size) == "number" and size > 0 and now[i] ~= nil and (now[i] ~= size or (drawn and drawn ~= size)) then
				local done = false
				if type(FCF_SetChatWindowFontSize) == "function" and drawn then
					done = pcall(FCF_SetChatWindowFontSize, nil, frame, size)
				end
				if not done then done = pcall(SetChatWindowSize, i, size) end
				if done then result.chatSizes = true end
			end
		end
	end
	-- The Cooldown Manager last: this class's layouts only, one SetLayoutData right before the reload (Blizzard reads it
	-- once per session, CooldownManager.lua).
	if parts.cdm and pkg.cdm and ns.CDM then
		local ok, outcome = pcall(ns.CDM.Write, pkg.cdm, mode) -- reload follows (Package.ApplyAndReload)
		result.cdm = ok and outcome or "failed"
		if result.cdm == "written" or result.cdm == "same" then result.cdmCount = (ns.CDM.Count(pkg.cdm)) end
	end
	return result
end

local function Wrote(result)
	return (result.cvars + result.macrosMade + result.macrosEdited + result.slots + result.slotsFailed + result.keys + result.system) > 0
		or result.layout == "added" or result.layout == "replaced" or result.layout == "activated" or result.showBars == true or result.chatSizes == true
		or result.cdm == "written" or result.emSettings == "edited" or result.emSettings == "added"
end

-- Writes the package's parts outside SpookieUI's settings, then reloads the interface in the same click (only when
-- something was written). Only from a click, never in combat or with something on the cursor. what: the label of the
-- chat line after the reload ("Spookie's setup", "Original UI"). Returns the result, or nil and a reason
-- (Package.REASONS).
-- Game settings and chat font sizes only, with no reload (both take effect at once): Quality of life's outside part
-- (UI/Setup.lua Setup.QolOutside). Anything else in pkg is left out. Returns the result, or nil and a reason.
function Package.ApplyNow(pkg)
	if type(pkg) ~= "table" then return nil, "foreign" end
	local why = Package.Blocked()
	if why then return nil, why end
	local result = WriteOutside({ cvars = pkg.cvars, chatSizes = pkg.chatSizes, showBars = pkg.showBars, emSettings = pkg.emSettings },
		{ cvars = true, editMode = true, emSettings = pkg.emSettings ~= nil }, "spookie")
	Package.ForgetSnapshot()
	return result
end

function Package.ApplyAndReload(pkg, parts, mode, what, extra)
	if type(pkg) ~= "table" then return nil, "foreign" end
	local why = Package.Blocked()
	if why then return nil, why end
	parts = parts or {}
	local result = WriteOutside(pkg, parts, mode or "spookie")
	Package.ForgetSnapshot() -- the UI read before this is not the one now
	local summary = { what = what or "UI package", at = Now(), who = ns.CharacterKey(), cvars = result.cvars, macros = result.macrosMade + result.macrosEdited,
		macrosFull = result.macrosFull, slots = result.slots, failed = result.slotsFailed, keys = result.keys, layout = result.layout,
		layoutName = result.layoutName, emSettings = result.emSettings, emName = result.emName, barsSkipped = result.barsSkipped, showBars = result.showBars, chatSizes = result.chatSizes,
		cdm = result.cdm, cdmCount = result.cdmCount, system = result.system, systemSkipped = result.systemSkipped, gxRestart = result.gxRestart }
	for k, v in pairs(extra or {}) do summary[k] = v end
	result.summary = summary
	-- extra.rxp: RestedXP Guides' settings the setup wrote (UI/Setup.lua ApplyRXP): RXP saves them at a reload too
	if Wrote(result) or (extra and (tonumber(extra.rxp) or 0) > 0) then
		SpookieUIDB.packageReport = summary
		result.reloaded = true
		Package.Reload()
	else
		SpookieUIDB.packageReport = nil
	end
	return result
end

local LAYOUT_WORDS = {
	full = "Edit Mode has 5 layouts for the account and 5 for this character; delete one to add the layout",
	open = "the layout waits: Edit Mode was open",
	unavailable = "the Edit Mode layout is not available on this client",
	failed = "the Edit Mode layout could not be written",
}
-- The Cooldown Manager's outcomes that leave it as it was (CooldownManager.lua Plan / Write); "class", "none" and
-- "same" say nothing.
local CDM_WORDS = {
	open = "the Cooldown Manager waits: its settings were open",
	unavailable = "the Cooldown Manager is not available on this client",
	waiting = "the Cooldown Manager's data had not arrived yet",
	unreadable = "the Cooldown Manager's data could not be read, so it was left as it is",
	format = "the Cooldown Manager's data is in a format this SpookieUI does not know, so it was left as it is",
	full = "the Cooldown Manager was left out: it would have more than 5 layouts, delete one in its settings",
	client = "the Cooldown Manager could not be written on this client",
	failed = "the Cooldown Manager could not be written",
}

-- The chat line after the reload a package asked for: once, for this character, within 5 minutes.
function Package.ReportLine(info)
	if type(info) ~= "table" then return nil end
	local parts = {}
	if info.layout == "added" or info.layout == "replaced" or info.layout == "activated" then parts[#parts + 1] = "Edit Mode layout" .. (info.layoutName and (" " .. tostring(info.layoutName)) or "") end
	if info.emSettings == "edited" or info.emSettings == "added" then parts[#parts + 1] = "Edit Mode settings" .. (info.emName and (" in " .. tostring(info.emName)) or "") end
	if info.showBars then parts[#parts + 1] = "the action bars shown" end
	if info.chatSizes then parts[#parts + 1] = "the chat text size" end
	if (info.keys or 0) > 0 then parts[#parts + 1] = Plural(info.keys, "key binding") end
	if (info.slots or 0) > 0 then parts[#parts + 1] = Plural(info.slots, "bar slot") end
	if (info.rxp or 0) > 0 then parts[#parts + 1] = "the leveling guide" end
	if (info.macros or 0) > 0 then parts[#parts + 1] = Plural(info.macros, "macro") end
	if (info.cvars or 0) > 0 then parts[#parts + 1] = Plural(info.cvars, "game setting") end
	if (info.system or 0) > 0 then parts[#parts + 1] = Plural(info.system, "system setting") end
	if info.cdm == "written" then
		parts[#parts + 1] = (info.cdmCount or 0) > 0 and ("the Cooldown Manager (%s)"):format(Plural(info.cdmCount, "spell")) or "the Cooldown Manager"
	end
	local text = ("%s: %s."):format(tostring(info.what or "UI package"), #parts > 0 and table.concat(parts, ", ") or "nothing needed changing")
	local notes = {}
	if LAYOUT_WORDS[info.layout or ""] then notes[#notes + 1] = LAYOUT_WORDS[info.layout] end
	if LAYOUT_WORDS[info.emSettings or ""] then notes[#notes + 1] = (LAYOUT_WORDS[info.emSettings]:gsub("the Edit Mode layout", "the Edit Mode settings"):gsub("the layout waits", "the Edit Mode settings wait")) end
	if info.barsSkipped == "class" then notes[#notes + 1] = "the bars were left out: made by another class" end
	if info.cdm == "class" then notes[#notes + 1] = "the Cooldown Manager was left out: made by another class" end
	if CDM_WORDS[info.cdm or ""] then notes[#notes + 1] = CDM_WORDS[info.cdm] end
	if info.settingsSkipped == "full" then notes[#notes + 1] = "settings not restored: 50 profiles, delete one"
	elseif info.settingsSkipped then notes[#notes + 1] = "settings not restored" end
	if (info.failed or 0) > 0 then notes[#notes + 1] = Plural(info.failed, "slot") .. " could not be placed" end
	if (info.macrosFull or 0) > 0 then notes[#notes + 1] = Plural(info.macrosFull, "macro") .. " did not fit (macro slots full)" end
	if (info.systemSkipped or 0) > 0 then notes[#notes + 1] = Plural(info.systemSkipped, "graphics value") .. " not supported here, left as yours" end
	if #notes > 0 then text = text .. " " .. table.concat(notes, "; "):gsub("^%l", string.upper) .. "." end
	return text
end

function Package.Report()
	local info = SpookieUIDB and SpookieUIDB.packageReport
	if type(info) ~= "table" then return nil end
	SpookieUIDB.packageReport = nil
	if info.who ~= ns.CharacterKey() or (Now() - (tonumber(info.at) or 0)) > 300 then return nil end
	local line = Package.ReportLine(info)
	if line then ns.Print(line) end
	return info
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", ns.Guard("ui package")(function(self)
	self:UnregisterAllEvents()
	C_Timer.After(2, ns.Guard("ui package")(function() Package.Report() end))
end))
