-- Farming's side towards the game and the data pack (2026-11-20; what the old window's lists needed beside it went with
-- them on 2026-12-22): prices, item names, the player's level and skills through L.Deps(), which a test may replace; the
-- pack loaded once (never in combat); the materials whose name holds a text. No frames. The farm list is Farms.lua.
-- Every path that loads the pack goes through L.Load.
local _, ns = ...

local L = {}
ns.FarmLists = L

local Plain, Call = ns.Plain, ns.Call

-- Blizzard's skill lines (GetProfessionInfo's 7th return).
L.SKILL_LINE = { skin = 393, herb = 182, mine = 186, fish = 356 }
-- The icons of what is counted (the mockup's icons.json: the real Warcraft icons).
L.ICON = {
	kills = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", skins = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
	casts = "Interface\\Icons\\Trade_Fishing", herbs = "Interface\\Icons\\Trade_Herbalism", ore = "Interface\\Icons\\Trade_Mining",
	time = "Interface\\Icons\\INV_Misc_PocketWatch_01", loot = "Interface\\Icons\\INV_Misc_Bag_10", gold = "Interface\\Icons\\INV_Misc_Coin_01",
	unknown = "Interface\\Icons\\INV_Misc_QuestionMark", chest = "Interface\\Icons\\INV_Box_01",
}
-- For my level: water where at least this share of the casts land (Model.Landing).
L.LAND_MIN = 0.5

--------------------------------------------------------------------------------
-- The game's side (a test replaces L.deps)
--------------------------------------------------------------------------------

local function Professions()
	local P = ns.Professions
	return P and P.MyProfessions and P.MyProfessions() or {}
end

local names, asked = {}, {} -- itemID -> name; itemID -> true once its data was asked for (once a session)
local zoneNames = {} -- uiMapID -> name (false: the client gave none)
local real -- the real deps, made once (their functions read the game when called)
function L.RealDeps()
	if real then return real end
	local deps = ns.FarmModel.Deps()
	deps.player = function()
		local skills = {}
		for _, prof in ipairs(Professions()) do
			for tab, line in pairs(L.SKILL_LINE) do
				if prof.line == line then skills[tab] = prof.skill or 0 end
			end
		end
		return { level = Plain(Call(UnitLevel, "player"), "number") or 1, skills = skills }
	end
	-- An item's name and icon (nil while the client has not loaded it; asked for once).
	deps.item = function(itemID)
		local name = names[itemID]
		local icon = C_Item and C_Item.GetItemIconByID and Plain(Call(C_Item.GetItemIconByID, itemID), "number")
		if not name then
			name = C_Item and C_Item.GetItemNameByID and Plain(Call(C_Item.GetItemNameByID, itemID), "string")
			if not name and C_Item and C_Item.GetItemInfo then name = Plain((Call(C_Item.GetItemInfo, itemID)), "string") end
			if name then names[itemID] = name
			elseif not asked[itemID] then
				asked[itemID] = true
				L.missing = true
				if C_Item and C_Item.RequestLoadItemDataByID then Call(C_Item.RequestLoadItemDataByID, itemID) end
			else
				L.missing = true
			end
		end
		return name, icon or 134400
	end
	deps.zone = function(uiMap)
		local hit = zoneNames[uiMap]
		if hit ~= nil then return hit or nil end
		local info = C_Map and C_Map.GetMapInfo and Call(C_Map.GetMapInfo, uiMap)
		local name = type(info) == "table" and Plain(info.name, "string") or nil
		zoneNames[uiMap] = name or false
		return name
	end
	deps.zoneLevels = function(uiMap)
		local Z = ns.ZoneLevels
		if Z and Z.Range then return Z.Range(uiMap) end
		return nil
	end
	real = deps
	return deps
end

function L.Deps() return L.deps or L.RealDeps() end
-- A name arrived (GET_ITEM_INFO_RECEIVED): it is read again at the next look.
function L.Arrived(itemID) if itemID then asked[itemID] = nil end end

--------------------------------------------------------------------------------
-- The pack
--------------------------------------------------------------------------------

local pack, items
local why

function L.WhyText(reason)
	reason = reason or why
	if reason == nil then return nil end
	return ns.FarmData.WhyText(reason)
end

-- Loads the pack (never in combat) and keeps the table for the lists; true, or false and the reason.
function L.Load()
	local FD = ns.FarmData
	if pack and FD.Loaded() then return true end
	local ok, reason = FD.Load()
	if not ok then pack, items, why = nil, nil, reason return false, reason end
	pack = FD.Pack()
	why, items = nil, nil
	return true
end
function L.Why() return why end

local function Lower(s) return (s or ""):lower() end

-- Every material of the pack, lowest id first.
local function Items()
	if items then return items end
	items = {}
	for itemID in pairs(pack.rows) do items[#items + 1] = itemID end
	table.sort(items)
	return items
end

-- The materials whose name holds the text, best match first (exact, start, a word's start, inside): { itemID, name }.
function L.Materials(text, deps, max)
	local q = Lower(strtrim(text or ""))
	if q == "" or not pack then return {} end
	local out = {}
	for _, itemID in ipairs(Items()) do
		local name = deps.item(itemID)
		if name then
			local n = Lower(name)
			local at = n:find(q, 1, true)
			if at then
				local rank = n == q and 1 or at == 1 and 2 or n:sub(at - 1, at - 1) == " " and 3 or 4
				out[#out + 1] = { item = itemID, name = name, rank = rank }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.name < b.name
	end)
	if max then for i = #out, max + 1, -1 do out[i] = nil end end
	return out
end

-- docs/harness: as after a /reload.
function L.ForgetSession()
	pack, items, why, real = nil, nil, nil, nil
	wipe(names)
	wipe(asked)
	wipe(zoneNames)
end
