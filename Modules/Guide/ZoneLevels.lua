-- Guide > Map and arrow: "Zone levels on the map" - the recommended level range after a zone's name in the world
-- map's hover label ("The Barrens (10-25)"), coloured as Blizzard colours it. Setting zoneLevels on the Map and arrow
-- page (Modules/Guide/Navigation.lua); Navigation's Refresh hands it over through ZoneLevels.Refresh.
--
-- Blizzard already does this (Blizzard_SharedMapDataProviders/AreaLabelDataProvider.lua, AreaLabelFrameMixin:OnUpdate):
-- for the zone under the cursor (C_Map.GetMapInfoAtPosition, a map other than the shown one) it appends
-- " (min-max)" from C_Map.GetMapLevels. Forever's UiMap rows carry no ContentTuningID, so GetMapLevels returns
-- nothing and the label shows the bare name. The ranges come from Data/ZoneLevels.lua instead; a zone the client
-- does give levels for uses the client's (and Blizzard then appends them itself, so ours stays hidden).
--
-- Colour, exactly Blizzard's: under the range GetQuestDifficultyColor(min) (red far under, orange, yellow close),
-- inside it QuestDifficultyColors.difficult (yellow), over it GetQuestDifficultyColor(max - 2) (green, grey far over).
--
-- Taint (FOREVER-RULEBOOK "Two map taint vectors"): nothing of Blizzard's is written. The label frame is found by
-- reading WorldMapFrame.dataProviders; our own frame is parented to it (its scale, strata and visibility) and holds
-- our own FontString with the label name's font object, anchored right of Blizzard's Name. Blizzard's Name text is
-- only read: ours shows only while it holds exactly the hovered zone's name (no POI, banner or invasion label over
-- it, and no range of Blizzard's own). The map is not protected; nothing here is secure.

local _, ns = ...

local ZoneLevels = {}
ns.ZoneLevels = ZoneLevels

local issecretvalue = issecretvalue or function() return false end
local Guard = ns.Guard("zone levels")

local db
local label  -- Blizzard's area label frame (read only)
local holder -- our frame on it
local text   -- our FontString
local shownKey

local IsPlain = ns.IsPlain

local function Enabled()
	return db and db.zoneLevels and ns.Data and ns.Data.ZoneLevels and true or false
end

-- The range for a zone: the client's levels when it has them, else Data/ZoneLevels.lua. min, max, estimated.
function ZoneLevels.Range(mapID)
	if C_Map.GetMapLevels then
		local low, high = C_Map.GetMapLevels(mapID)
		if IsPlain(low) and IsPlain(high) and type(low) == "number" and type(high) == "number" and low > 0 and high > 0 then
			return low, high, false
		end
	end
	local entry = ns.Data and ns.Data.ZoneLevels and ns.Data.ZoneLevels[mapID]
	if entry then return entry[1], entry[2], entry.estimated == true end
end

-- Blizzard's colour for a range against the player's level (AreaLabelDataProvider.lua). r, g, b.
function ZoneLevels.Color(low, high, level)
	local color
	if level < low then
		color = GetQuestDifficultyColor(low)
	elseif level > high then
		color = GetQuestDifficultyColor(high - 2) -- Blizzard: so zones entirely below the player are not yellow
	else
		color = QuestDifficultyColors and QuestDifficultyColors.difficult
	end
	if type(color) ~= "table" or not color.r then return 1, 0.82, 0 end
	return color.r, color.g, color.b
end

function ZoneLevels.Format(low, high, estimated)
	local range = low == high and tostring(high) or (low .. "-" .. high)
	return " (" .. (estimated and "~" or "") .. range .. ")"
end

local function Hide()
	if text and shownKey then text:Hide() end
	shownKey = nil
end

-- The last frame's map and cursor: unchanged, the area under it is the same, so no map lookup (a table) per frame.
local lastMap, lastX, lastY, lastInfo
local function Forget()
	lastMap, lastX, lastY, lastInfo = nil, nil, nil, nil
	Hide()
end

-- The cursor's position on the canvas, as Blizzard reads it.
local function Cursor(map)
	if InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled() and map.GetNormalizedGamepadCursorPosition then
		return map:GetNormalizedGamepadCursorPosition()
	end
	return map:GetNormalizedCursorPosition()
end

local function Update()
	local map = WorldMapFrame
	if not (Enabled() and label and map and map.IsCanvasMouseFocus and map:IsCanvasMouseFocus()) then Hide() return end
	local name = label.Name:GetText()
	if not IsPlain(name) or name == "" then Hide() return end
	local mapID = map:GetMapID()
	local x, y = Cursor(map)
	if not (mapID and IsPlain(x) and IsPlain(y)) then Hide() return end
	local info = lastInfo
	if not (x == lastX and y == lastY and mapID == lastMap) then
		info = C_Map.GetMapInfoAtPosition(mapID, x, y)
		lastMap, lastX, lastY, lastInfo = mapID, x, y, info
	end
	if not (info and IsPlain(info.mapID) and info.mapID ~= mapID and IsPlain(info.name) and info.name == name) then Hide() return end
	local low, high, estimated = ZoneLevels.Range(info.mapID)
	if not low then Hide() return end
	local level = UnitLevel("player") or 1
	local key = info.mapID .. ":" .. level .. ":" .. low .. ":" .. high
	if key == shownKey then return end
	shownKey = key
	text:SetText(ZoneLevels.Format(low, high, estimated))
	text:SetTextColor(ZoneLevels.Color(low, high, level))
	text:Show()
end

-- Blizzard's area label: the data provider whose Label holds Name and labelInfoByType. Read only.
local function FindLabel()
	for provider in pairs(WorldMapFrame.dataProviders or {}) do
		local frame = type(provider) == "table" and provider.Label
		if type(frame) == "table" and frame.Name and frame.labelInfoByType then return frame end
	end
end

local function Build()
	if holder or not WorldMapFrame then return end
	label = FindLabel()
	if not label then return end
	holder = CreateFrame("Frame", nil, label)
	holder:SetSize(1, 1)
	holder:SetPoint("TOPLEFT", label, "TOPLEFT")
	text = holder:CreateFontString(nil, "OVERLAY")
	local font = label.Name.GetFontObject and label.Name:GetFontObject()
	if font then text:SetFontObject(font) else text:SetFont(label.Name:GetFont()) end
	text:SetPoint("LEFT", label.Name, "RIGHT", 0, 0)
	text:Hide()
	holder:SetScript("OnUpdate", Guard(Update))
	holder:SetScript("OnHide", Guard(Forget))
end

local loader = CreateFrame("Frame")
loader:SetScript("OnEvent", Guard(function(self, _, addon)
	if addon == "Blizzard_WorldMap" then
		self:UnregisterAllEvents()
		Build()
	end
end))

-- Navigation's Refresh (every option change on the Map and arrow page, and at login).
-- Off: nothing is built and the map addon is not waited for (plan 2026-10-12 Task 26).
function ZoneLevels.Refresh(settings)
	db = settings
	loader:UnregisterAllEvents()
	if not holder and Enabled() then
		if C_AddOns.IsAddOnLoaded("Blizzard_WorldMap") then Build() else loader:RegisterEvent("ADDON_LOADED") end
	end
	Forget()
	if holder then holder:SetShown(Enabled()) end
end

-- docs/harness/run.lua: our frame and FontString, and one update as the frame's OnUpdate runs it.
function ZoneLevels.StateForTest() return holder, text, label end
ZoneLevels.UpdateForTest = Update
-- docs/harness/run.lua: forget the frame, so a stand-in map gets one of its own.
function ZoneLevels.ResetForTest()
	holder, text, label, shownKey = nil, nil, nil, nil
	lastMap, lastX, lastY, lastInfo = nil, nil, nil, nil
end
