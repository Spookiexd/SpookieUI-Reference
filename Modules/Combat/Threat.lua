-- Combat > Threat meter (wave 2, docs/mockups/wave2.html "Threat" and the Threat meter page): your target's threat
-- list in Blizzard's damage meter look (ui-damagemeters-header-bar, DamageMeterEntryTemplate's bar atlas and
-- NumberFontNormal), hanging under the target frame. Rows in class colours, sorted, a red Pull aggro row at your pull
-- point, your value in Blizzard's threat colour (GetThreatStatusColor) and red past the warning. One sound when you
-- pass the warning (90 % of your pull point), armed again below 80 %. Tanking: no Pull aggro row, no sound, "tanking"
-- in the header. No hostile mob in the fight: nothing at all, never an empty frame.
--
-- What the game gives decides how it runs (/spookie threatprobe tells which, docs/mockups/wave2.html "Probe"):
--   readable  the full meter above.
--   secret    UnitDetailedThreatSituation's values are secret: the bars and percentages still show - the engine sizes
--             them (StatusBar:SetValue and SetMinMaxValues take secrets, AllowedWhenTainted) and prints them
--             (FontString:SetFormattedText) - but nothing is compared: rows in group order (the tank, you, the rest),
--             no Pull aggro row, no sound, "unsorted" in the header.
--   hidden    nothing comes back (the rulebook's live dump: UnitThreatSituation(target) nil on a mob in combat). No
--             meter; after such a group fight the page shows one attention band.
-- Cost: the threat events are registered only while a hostile mob is your target in a fight; every update they ask for
-- is batched into one redraw 0.2 s later.
local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local MODULE_ID = "threat"
local Guard = ns.Guard("threat meter")
local issecret = issecretvalue or function() return false end

local db
-- Lazy start (Core.lua def.Start): db is nil until the meter was on. The options preview and the self-test's stand-in
-- draw before that, with the saved settings.
local function Settings() return db or ns.GetDB(MODULE_ID) end
local unlocked, testing = false, false
local shared = false -- the one move mode shows its sample (UI/MoveMode.lua)
local meter, mover, previewMeter
local pending = false
local armed = true
local fightVerdict, fightTracked, fightGroup
local fadeToken = 0
local updates = 0 -- redraws done, for the harness (batching)

local MAX_ROWS = 10
-- Blizzard's damage meter window (Blizzard_DamageMeter/DamageMeterSessionWindow.xml, DamageMeterEntry.xml,
-- DamageMeterConstants.lua): a 32-high header bar, its title 9 down, bars 24 high with 4 between them, each with a
-- square icon and the shadow backing, over the window's own dark background. The meter is a window of that kind
-- (0.87.25): a fixed width and height, the rows that fit shown.
local ROW, GAP, HEADER, TOP_PAD = 24, 4, 32, 2
local BACK_ATLAS, SHADOW_ATLAS, SHADOW_EDGE_ATLAS = "damagemeters-background", "ui-damagemeters-bar-shadowbg", "ui-damagemeters-bar-shadowedge"
local BATCH = 0.2
local HOLD, FADE = 2, 0.2
local PULL_COLOR = { 0.878, 0.220, 0.165 }
local BAR_ATLAS = "UI-HUD-CoolDownManager-Bar"
local HEADER_ATLAS = "ui-damagemeters-header-bar"
local DEFAULT_POINT = { -404, 274 } -- the meter's top left from the screen's centre: under the target frame (mockup 278, 110)

local Plain = ns.Plain

local function HasAtlas(name)
	return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end

local function FontOr(texture, name, fallbackSize)
	local object = _G[name]
	if type(object) == "table" then
		pcall(texture.SetFontObject, texture, object)
	else
		texture:SetFont(Style.GAME_FONT, fallbackSize, "OUTLINE")
	end
end

--------------------------------------------------------------------------------
-- The meter's frames
--------------------------------------------------------------------------------

local function NewRow(m, index)
	local r = CreateFrame("Frame", nil, m)
	r:SetHeight(ROW)
	r:SetPoint("TOPLEFT", m, "TOPLEFT", 0, -(HEADER + TOP_PAD + (index - 1) * (ROW + GAP)))
	r:SetPoint("RIGHT", m, "RIGHT", 0, 0)
	r.iconBack = r:CreateTexture(nil, "BACKGROUND")
	r.iconBack:SetColorTexture(0, 0, 0, 1)
	r.iconBack:SetSize(ROW, ROW)
	r.iconBack:SetPoint("LEFT")
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetAllPoints(r.iconBack)
	r.bar = CreateFrame("StatusBar", nil, r)
	r.bar:SetPoint("TOPLEFT", r.iconBack, "TOPRIGHT", 2, 0)
	r.bar:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", 0, 0)
	if HasAtlas(BAR_ATLAS) then r.bar:SetStatusBarTexture(BAR_ATLAS) else r.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar") end
	r.bar:SetMinMaxValues(0, 100)
	r.bar:SetValue(0)
	r.bg = r.bar:CreateTexture(nil, "BACKGROUND")
	r.bg:SetAllPoints()
	if HasAtlas(SHADOW_ATLAS) then r.bg:SetAtlas(SHADOW_ATLAS) else r.bg:SetColorTexture(0, 0, 0, 0.52) end
	if HasAtlas(SHADOW_EDGE_ATLAS) then
		r.bgEdge = r.bar:CreateTexture(nil, "OVERLAY")
		r.bgEdge:SetAtlas(SHADOW_EDGE_ATLAS)
		r.bgEdge:SetPoint("TOPLEFT", -2, 2)
		r.bgEdge:SetPoint("BOTTOMRIGHT", 2, -2)
	end
	r.value = r.bar:CreateFontString(nil, "OVERLAY")
	FontOr(r.value, "NumberFontNormal", 12)
	r.value:SetPoint("RIGHT", -3, 0)
	r.value:SetJustifyH("RIGHT")
	r.name = r.bar:CreateFontString(nil, "OVERLAY")
	FontOr(r.name, "NumberFontNormal", 12)
	r.name:SetPoint("LEFT", 4, 0)
	r.name:SetPoint("RIGHT", r.value, "LEFT", -6, 0)
	r.name:SetJustifyH("LEFT")
	r.name:SetWordWrap(false)
	-- Your row: a 1-unit light frame around the bar.
	r.edges = {}
	for i = 1, 4 do
		local edge = r.bar:CreateTexture(nil, "OVERLAY", nil, 2)
		edge:SetColorTexture(1, 1, 1, 0.55)
		r.edges[i] = edge
	end
	r.edges[1]:SetPoint("TOPLEFT", -1, 1) r.edges[1]:SetPoint("TOPRIGHT", 1, 1) r.edges[1]:SetHeight(1)
	r.edges[2]:SetPoint("BOTTOMLEFT", -1, -1) r.edges[2]:SetPoint("BOTTOMRIGHT", 1, -1) r.edges[2]:SetHeight(1)
	r.edges[3]:SetPoint("TOPLEFT", -1, 1) r.edges[3]:SetPoint("BOTTOMLEFT", -1, -1) r.edges[3]:SetWidth(1)
	r.edges[4]:SetPoint("TOPRIGHT", 1, 1) r.edges[4]:SetPoint("BOTTOMRIGHT", 1, -1) r.edges[4]:SetWidth(1)
	r:Hide()
	return r
end

local function NewMeter(parent)
	local m = CreateFrame("Frame", nil, parent)
	m:SetSize(220, HEADER)
	m.back = m:CreateTexture(nil, "BACKGROUND", nil, -1)
	m.back:SetAllPoints()
	if HasAtlas(BACK_ATLAS) then m.back:SetAtlas(BACK_ATLAS) else m.back:SetColorTexture(0, 0, 0, 0.45) end
	m.header = m:CreateTexture(nil, "BACKGROUND")
	m.header:SetPoint("TOPLEFT")
	m.header:SetPoint("TOPRIGHT")
	m.header:SetHeight(HEADER)
	if HasAtlas(HEADER_ATLAS) then
		m.header:SetAtlas(HEADER_ATLAS)
	else
		m.header:SetColorTexture(0.10, 0.09, 0.07, 0.95)
	end
	-- A cog at the header's right, as the damage meter's settings button (0.87.34, report 2026-10-11): opens this page.
	-- The meter itself takes no mouse; only the cog does.
	m.cog = CreateFrame("Button", nil, m)
	m.cog:SetSize(27, 27)
	m.cog:SetPoint("TOPRIGHT", m.header, "TOPRIGHT", -3, -2)
	-- Blizzard_DamageMeter DamageMeterSettingsDropdownButton.xml's own cog atlases, so the two meters match.
	m.cog.icon = m.cog:CreateTexture(nil, "ARTWORK")
	m.cog.icon:SetPoint("CENTER")
	local function Cog(state)
		local name = "common-dropdown-a-button-settings" .. (state and ("-" .. state) or "") .. "-shadowless"
		if not m.cog.icon:SetAtlas(name, true) then m.cog.icon:SetTexture("Interface/Buttons/UI-OptionsButton") m.cog.icon:SetSize(16, 16) end
	end
	Cog()
	m.cog:SetScript("OnMouseDown", function() Cog("pressed") end)
	m.cog:SetScript("OnMouseUp", function(self) Cog(self:IsMouseOver() and "hover" or nil) end)
	m.cog:SetScript("OnClick", function()
		if ns.Panel and ns.Panel.ShowPage then ns.Panel.ShowPage(MODULE_ID) end
	end)
	m.cog:SetScript("OnEnter", function(self)
		Cog("hover")
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:SetText("Threat meter options", 1, 1, 1)
		GameTooltip:Show()
	end)
	m.cog:SetScript("OnLeave", function() Cog() GameTooltip:Hide() end)
	m.status = m:CreateFontString(nil, "OVERLAY")
	FontOr(m.status, "GameFontDisableSmall", 10)
	m.status:SetPoint("RIGHT", m.cog, "LEFT", -4, 0)
	m.title = m:CreateFontString(nil, "OVERLAY")
	FontOr(m.title, "GameFontNormalMed1", 13)
	m.title:SetPoint("TOPLEFT", m.header, "TOPLEFT", 8, -9)
	m.title:SetPoint("RIGHT", m.status, "LEFT", -6, 0)
	m.title:SetJustifyH("LEFT")
	m.title:SetWordWrap(false)
	m.rows = {}
	for i = 1, MAX_ROWS do m.rows[i] = NewRow(m, i) end
	m:Hide()
	return m
end

--------------------------------------------------------------------------------
-- Drawing one list (game data or a stand-in)
--------------------------------------------------------------------------------

local function ClassIcon(texture, class)
	class = Plain(class, "string")
	if not class then texture:SetTexture(nil) return end
	local atlas = "classicon-" .. class:lower()
	if HasAtlas(atlas) then
		texture:SetAtlas(atlas)
		texture:SetTexCoord(0.06, 0.94, 0.06, 0.94)
		return
	end
	local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
	if coords then
		texture:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
		texture:SetTexCoord(coords[1], coords[2], coords[3], coords[4])
	else
		texture:SetTexture(nil)
	end
end

-- A class's colour, grey when it is not known (UnitClass is plain on Forever, rulebook).
local function ClassRGB(class)
	return ns.ClassColor(class, 0.6, 0.6, 0.6)
end

-- Blizzard's threat colour for a plain status (0-3); white for 0 or unknown.
local function StatusColor(status)
	status = Plain(status, "number")
	if not status or status <= 0 or not GetThreatStatusColor then return 1, 1, 1 end
	local ok, r, g, b = pcall(GetThreatStatusColor, status)
	if ok and type(r) == "number" then return r, g, b end
	return 1, 1, 1
end

-- The rows in the order drawn. Readable: by value, the Pull aggro row among them. Secret: nothing is compared -
-- the tanks first, then you, then the rest as the group lists them (role and "is it me" are plain answers).
local function ByValue(a, b)
	local va, vb = a.raw or 0, b.raw or 0
	if va ~= vb then return va > vb end
	return a.order < b.order
end

-- m: the meter whose list and Pull aggro row are reused (M3: no new tables per update).
local function Ordered(data, m)
	local db = Settings()
	local list = m.orderBuf
	if not list then list = {} m.orderBuf = list end
	for i = #list, 1, -1 do list[i] = nil end
	if data.secret then
		for _, row in ipairs(data.rows) do if row.role == "TANK" and not row.me then list[#list + 1] = row end end
		for _, row in ipairs(data.rows) do if row.me then list[#list + 1] = row end end
		for _, row in ipairs(data.rows) do if row.role ~= "TANK" and not row.me then list[#list + 1] = row end end
		return list
	end
	for _, row in ipairs(data.rows) do list[#list + 1] = row end
	if data.pull and db.pullRow and not data.tanking then
		local pull = m.pullBuf
		if not pull then pull = { pull = true, name = "Pull aggro" } m.pullBuf = pull end
		pull.raw = data.pull
		list[#list + 1] = pull
	end
	for index, row in ipairs(list) do row.order = index end
	table.sort(list, ByValue)
	return list
end

local function DrawRow(r, row, data, maxValue, interpolation)
	r.bar:SetMinMaxValues(0, maxValue)
	local value = row.raw -- may be secret: only type() and the setter touch it
	if type(value) == "nil" then value = 0 end
	if interpolation then r.bar:SetValue(value, interpolation) else r.bar:SetValue(value) end
	local fill = r.bar:GetStatusBarTexture()
	if row.pull then
		-- Blizzard's alert sign, not an empty black box (the user, 2026-10-08)
		r.icon:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
		r.icon:SetTexCoord(0, 1, 0, 1)
		r.iconBack:SetColorTexture(0, 0, 0, 0)
		fill:SetVertexColor(PULL_COLOR[1], PULL_COLOR[2], PULL_COLOR[3], 1)
		r.name:SetText(row.name)
		r.value:SetFormattedText("%d%%", math.floor(row.raw + 0.5))
		r.value:SetTextColor(1, 1, 1)
		for _, edge in ipairs(r.edges) do edge:Hide() end
		r:Show()
		return
	end
	r.iconBack:SetColorTexture(0, 0, 0, 1)
	if row.portrait then
		if not pcall(SetPortraitTexture, r.icon, row.portrait) then r.icon:SetTexture(nil) end
		r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	else
		ClassIcon(r.icon, row.class)
	end
	local cr, cg, cb = ClassRGB(row.class)
	if not pcall(fill.SetVertexColor, fill, cr, cg, cb, 1) then fill:SetVertexColor(0.6, 0.6, 0.6, 1) end
	r.name:SetText(row.name)
	if data.secret then
		r.value:SetFormattedText("%.0f%%", row.raw)
		r.value:SetTextColor(1, 1, 1)
	else
		r.value:SetFormattedText("%d%%", math.floor((row.raw or 0) + 0.5))
		local yourPet = row.unit == "pet"
		if row.me or yourPet then
			local pull = row.me and (not data.tanking and data.pull) or (yourPet and row.tanking ~= true and (row.pullAt or 110))
			local warnAt = pull and pull * (Settings().warnAt or 90) / 100
			if warnAt and (row.raw or 0) >= warnAt then
				r.value:SetTextColor(StatusColor(3))
			else
				r.value:SetTextColor(StatusColor(row.status))
			end
		else
			r.value:SetTextColor(1, 1, 1)
		end
	end
	for _, edge in ipairs(r.edges) do edge:SetShown(row.me and true or false) end
	r:Show()
end

-- m: a meter; data = { mobName, rows = { { name, class, raw, status, tanking, me, role, portrait } }, secret, tanking,
-- pull }. Every value may be secret when data.secret; then none is compared.
local function Render(m, data, limit)
	local db = Settings()
	m:SetWidth(db.width or 300)
	m.back:SetAlpha(math.max(0, math.min(100, tonumber(db.background) or 100)) / 100)
	-- Bar height: each row and its class icon, set again on every draw so the slider shows at once.
	local rowH = math.max(12, math.min(40, tonumber(db.rowHeight) or ROW))
	for i = 1, MAX_ROWS do
		local r = m.rows[i]
		r:SetHeight(rowH)
		r:SetPoint("TOPLEFT", m, "TOPLEFT", 0, -(HEADER + TOP_PAD + (i - 1) * (rowH + GAP)))
		r.iconBack:SetSize(rowH, rowH)
	end
	-- The window's height decides how many rows fit (the preview grows to its rows instead).
	local height = math.max(80, math.min(400, tonumber(db.height) or 160))
	local fits = math.max(1, math.floor((height - HEADER - TOP_PAD + GAP) / (rowH + GAP)))
	m.title:SetText(data.mobName)
	m.status:SetText(data.secret and "unsorted" or (data.tanking and "tanking" or ""))
	local list = Ordered(data, m)
	local maxValue = 100
	if not data.secret then
		for _, row in ipairs(list) do if (row.raw or 0) > maxValue then maxValue = row.raw end end
	end
	local interpolation = (not Motion.reduced and Enum.StatusBarInterpolation) and Enum.StatusBarInterpolation.ExponentialEaseOut or nil
	limit = math.min(limit or db.rows or 6, MAX_ROWS, m.autoHeight and MAX_ROWS or fits)
	local shown = 0
	for i = 1, MAX_ROWS do
		local r, row = m.rows[i], list[i]
		if row and i <= limit then
			DrawRow(r, row, data, maxValue, interpolation)
			shown = shown + 1
		else
			r:Hide()
		end
	end
	if m.autoHeight then m:SetHeight(HEADER + TOP_PAD + shown * (rowH + GAP)) else m:SetHeight(height) end
	m.order = list
	m.shownRows = shown
	return list
end

--------------------------------------------------------------------------------
-- What the game gives
--------------------------------------------------------------------------------

local function IsMe(unit)
	if unit == "player" then return true end
	local ok, same = pcall(UnitIsUnit, unit, "player")
	return ok and Plain(same, "boolean") == true
end

-- The units that may be on the list, in the group's own order: you and your pet first in a party.
-- Built once (M3): the lists and the count of entries in use.
local PARTY_UNITS, RAID_UNITS = { { unit = "player" }, { unit = "pet", owner = "player" } }, {}
for i = 1, 4 do
	PARTY_UNITS[#PARTY_UNITS + 1] = { unit = "party" .. i }
	PARTY_UNITS[#PARTY_UNITS + 1] = { unit = "partypet" .. i, owner = "party" .. i }
end
for i = 1, 40 do
	RAID_UNITS[#RAID_UNITS + 1] = { unit = "raid" .. i }
	RAID_UNITS[#RAID_UNITS + 1] = { unit = "raidpet" .. i, owner = "raid" .. i }
end
local function GroupUnits()
	if IsInRaid() then return RAID_UNITS, math.min(GetNumGroupMembers() or 0, 40) * 2 end
	return PARTY_UNITS, #PARTY_UNITS
end

local function MobPresent()
	if not UnitExists("target") then return false end
	local okCan, can = pcall(UnitCanAttack, "player", "target")
	if okCan and Plain(can, "boolean") == false then return false end
	local okDead, dead = pcall(UnitIsDead, "target")
	if okDead and Plain(dead, "boolean") == true then return false end
	return true
end

local function InFight()
	if InCombatLockdown() then return true end
	local ok, combat = pcall(UnitAffectingCombat, "player")
	return ok and Plain(combat, "boolean") == true
end

local function GroupOK() return db.show == "always" or IsInGroup() end

local function Tracking()
	return db and db.enabled and GroupOK() and InFight() and MobPresent()
end

-- Melee reach for the fallback pull point (110 % in melee, 130 % beyond), from the swing timer's own range answer.
local function InMelee()
	if not (C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange and Enum.PlayerSwingType) then return false end
	local ok, inRange = pcall(C_SwingTimer.IsTargetWithinSwingRange, Enum.PlayerSwingType.MainHand)
	return ok and Plain(inRange, "boolean") == true
end

-- One data table and a pool of row tables, reused by every update (M3). The result lives until the next Collect.
local liveData, rowPool = { rows = {} }, {}

local function Collect()
	local data, rows = liveData, liveData.rows
	for i = #rows, 1, -1 do rows[i] = nil end
	data.secret, data.mobName, data.tanking, data.pull, data.mine = false, UnitName("target"), nil, nil, nil
	local mine
	local units, count = GroupUnits()
	for i = 1, count do
		local entry = units[i]
		local unit = entry.unit
		if UnitExists(unit) then
			local tanking, status, scaled, raw = UnitDetailedThreatSituation(unit, "target")
			if type(tanking) ~= "nil" or type(raw) ~= "nil" then
				local _, class = UnitClass(entry.owner or unit)
				local roleOK, role = pcall(UnitGroupRolesAssigned, unit)
				local n = #rows + 1
				local row = rowPool[n]
				if not row then row = {} rowPool[n] = row end
				row.unit, row.name, row.class, row.tanking, row.status, row.scaled = unit, UnitName(unit), class, tanking, status, scaled
				row.raw, row.me, row.role, row.portrait = raw, IsMe(unit), roleOK and Plain(role, "string") or nil, entry.owner and unit or nil
				row.order = nil
				if issecret(tanking) or issecret(status) or issecret(scaled) or issecret(raw) then data.secret = true end
				rows[n] = row
				if row.me then mine = row end
			end
		end
	end
	if #data.rows == 0 then return nil end
	if data.secret then return data end
	-- Every row's own pull point (0.87.38): raw (its threat as a share of the tank's) over scaled (as a share of what pulls
	-- the mob) is where that unit takes aggro - 110 for one in melee, 130 at range, decided by the game for that unit.
	-- Your pet (melee) gets its own, not yours.
	for _, row in ipairs(data.rows) do
		row.raw = Plain(row.raw, "number") or 0
		local scaled = Plain(row.scaled, "number")
		row.pullAt = (scaled and scaled > 0 and row.raw > 0 and row.tanking ~= true) and row.raw / scaled * 100 or nil
	end
	if mine then
		data.tanking = mine.tanking == true
		if not data.tanking then
			local scaled = Plain(mine.scaled, "number")
			if scaled and scaled > 0 and mine.raw > 0 then
				data.pull = mine.raw / scaled * 100
			else
				data.pull = InMelee() and 110 or 130
			end
		end
	end
	data.mine = mine
	return data
end

-- One sound per crossing of the warning; armed again below 80 % of the pull point (or 5 points under a lower warning).
local function Warn(data)
	local mine = data.mine
	if data.secret or not mine or data.tanking or not data.pull then
		if data.tanking then armed = true end
		return
	end
	local warn = data.pull * (db.warnAt or 90) / 100
	local rearm = data.pull * math.min(80, (db.warnAt or 90) - 5) / 100
	if armed and mine.raw >= warn then
		armed = false
		if ns.AlertStack then ns.AlertStack.PlaySound(db.sound) end
	elseif not armed and mine.raw < rearm then
		armed = true
	end
end

local function Record(verdict)
	if verdict == "secret" or fightVerdict == "secret" then fightVerdict = "secret"
	elseif verdict == "readable" then fightVerdict = "readable" end
end

--------------------------------------------------------------------------------
-- Showing, the stand-in, events
--------------------------------------------------------------------------------

local function Moving() return (unlocked or testing or shared) and db and db.enabled end

local function ShowMeter()
	fadeToken = fadeToken + 1
	Motion.Stop(meter, "fade")
	meter:SetAlpha(1)
	meter:Show()
end

local function HideMeter()
	fadeToken = fadeToken + 1
	Motion.Stop(meter, "fade")
	meter:Hide()
	meter:SetAlpha(1)
end

-- The stand-in group of the mockup (test mode, Move, the preview, the self-test). opts: me (your value), tanking.
local function StandInData(opts)
	opts = opts or {}
	local _, class = UnitClass("player")
	local name = ns.PlayerFirstName and ns.PlayerFirstName() or "You"
	local data = { mobName = "Defias Overseer", secret = opts.secret and true or false, rows = {} }
	local rows = data.rows
	if opts.tanking then
		rows[1] = { name = name, class = class, raw = 100, status = 3, tanking = true, me = true }
		rows[2] = { name = "Velra", class = "MAGE", raw = 72, status = 0 }
		rows[3] = { name = "Tikka", class = "ROGUE", raw = 64, status = 0 }
		rows[4] = { name = "Ozul", class = "PRIEST", raw = 30, status = 0 }
		data.tanking = true
	else
		rows[1] = { name = "Grommash", class = "WARRIOR", raw = 100, status = 3, tanking = true, role = "TANK" }
		rows[2] = { name = name, class = class, raw = opts.me or 84, status = 1, me = true }
		rows[3] = { name = "Velra", class = "MAGE", raw = 61, status = 0 }
		rows[4] = { name = "Tikka", class = "ROGUE", raw = 55, status = 0 }
		rows[5] = { name = "Ozul", class = "PRIEST", raw = 22, status = 0 }
		data.pull = 130
	end
	data.mine = nil
	for _, row in ipairs(rows) do if row.me then data.mine = row end end
	return data
end

local threatEvents = CreateFrame("Frame")

local watching = false
local function WatchThreat(on)
	if on == watching then return end -- M3: registered once per change, not per batch
	watching = on
	if on then
		-- The list only for the mob the meter follows (your target); the situation unfiltered (it names the player).
		if C_EventUtils.IsEventValid("UNIT_THREAT_LIST_UPDATE") then threatEvents:RegisterUnitEvent("UNIT_THREAT_LIST_UPDATE", "target") end
		if C_EventUtils.IsEventValid("UNIT_THREAT_SITUATION_UPDATE") then threatEvents:RegisterEvent("UNIT_THREAT_SITUATION_UPDATE") end
	else
		threatEvents:UnregisterAllEvents()
	end
end

local function Update()
	pending = false
	if not (db and meter) then return end
	updates = updates + 1
	if Moving() then
		ShowMeter()
		Render(meter, StandInData())
		return
	end
	local tracking = Tracking()
	WatchThreat(tracking and true or false)
	if not tracking then
		-- Always: the meter stays up out of combat too, its header alone until a fight fills it.
		if db.enabled and db.show == "always" then
			ShowMeter()
			Render(meter, { mobName = "Threat", rows = {} })
		elseif not meter.fading then
			HideMeter()
		end
		return
	end
	fightTracked = true
	if IsInGroup() then fightGroup = true end
	local data = Collect()
	if not data then
		Record("hidden")
		HideMeter()
		return
	end
	Record(data.secret and "secret" or "readable")
	ShowMeter()
	Render(meter, data)
	Warn(data)
end

local GuardedUpdate = Guard(Update)

-- Every request in the next 0.2 s becomes one redraw.
local function Schedule()
	if pending then return end
	pending = true
	C_Timer.After(BATCH, GuardedUpdate)
end

threatEvents:SetScript("OnEvent", Guard(Schedule))

-- After a fight: what the game gave is kept (the page's band), the meter holds 2 s and fades out.
local function EndFight()
	if fightTracked then
		SpookieUIDB.probe = type(SpookieUIDB.probe) == "table" and SpookieUIDB.probe or {}
		local store = type(SpookieUIDB.probe.threat) == "table" and SpookieUIDB.probe.threat or {}
		SpookieUIDB.probe.threat = store
		store.lastFight = { verdict = fightVerdict or "hidden", group = fightGroup and true or false, at = time() }
	end
	fightVerdict, fightTracked, fightGroup = nil, nil, nil
	armed = true
	WatchThreat(false)
	if Moving() or not meter:IsShown() then return end
	if db.show == "always" then Schedule() return end -- stays up: back to the empty meter, no fade
	fadeToken = fadeToken + 1
	local token = fadeToken
	meter.fading = true
	C_Timer.After(HOLD, Guard(function()
		if token ~= fadeToken then meter.fading = nil return end
		Motion.Run(meter, "fade", FADE, 0, function(p) meter:SetAlpha(1 - p) end, function()
			meter.fading = nil
			if token == fadeToken then meter:Hide() meter:SetAlpha(1) end
		end, function(t) return t * t * t end)
	end))
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", ns.PetEventsLater(Guard(function(_, event) -- UNIT_PET a frame later (rulebook)
	if event == "PLAYER_REGEN_ENABLED" then
		EndFight()
	elseif event == "PLAYER_REGEN_DISABLED" then
		meter.fading = nil
		if mover then mover:Hide() end
		Schedule()
	else
		Schedule()
	end
end)))

--------------------------------------------------------------------------------
-- /spookie threatprobe [watch]
--------------------------------------------------------------------------------

local function Show(value)
	if issecret(value) then return "<secret>" end
	if type(value) == "number" then
		if value == math.floor(value) then return tostring(value) end
		return ("%.1f"):format(value)
	end
	if type(value) == "boolean" then return value and "true" or "false" end
	if type(value) == "nil" then return "nil" end
	return tostring(value)
end

local probeBar, probeText
local function EnginePath(raw, tanking)
	if not probeBar then
		probeBar = CreateFrame("StatusBar", nil, UIParent)
		probeBar:SetSize(10, 2)
		probeBar:SetMinMaxValues(0, 100)
		probeBar:Hide()
		probeText = probeBar:CreateFontString(nil, "OVERLAY")
		probeText:SetFont(Style.GAME_FONT, 10, "")
	end
	local okBar, errBar = pcall(probeBar.SetValue, probeBar, raw)
	local okText, errText = pcall(probeText.SetFormattedText, probeText, "%.0f%%", raw)
	local okColor, errColor = pcall(C_CurveUtil.EvaluateColorFromBoolean, tanking, CreateColor(1, 0, 0, 1), CreateColor(1, 1, 1, 1))
	local function Word(ok, err) return ok and "ok" or ("error " .. Show(err):sub(1, 60)) end
	return ("StatusBar:SetValue(secret) %s, SetFormattedText %s, EvaluateColorFromBoolean(isTanking) %s"):format(
		Word(okBar, errBar), Word(okText, errText), Word(okColor, errColor))
end

local function SaveProbe(key, value)
	SpookieUIDB.probe = type(SpookieUIDB.probe) == "table" and SpookieUIDB.probe or {}
	local store = type(SpookieUIDB.probe.threat) == "table" and SpookieUIDB.probe.threat or {}
	SpookieUIDB.probe.threat = store
	store[key] = value
end

-- One unit's answer for the probe: a line, whether anything came back, whether any of it was secret, the raw value and
-- the tanking flag (for the engine path test).
local function ProbeUnit(unit)
	local tanking, status, scaled, raw, value = UnitDetailedThreatSituation(unit, "target")
	local name = Show(UnitName(unit))
	if type(tanking) == "nil" and type(status) == "nil" and type(raw) == "nil" then
		return ("  %s  %s: UnitDetailedThreatSituation nothing (nil)"):format(unit, name), false, false
	end
	local secretNames = {}
	for _, pair in ipairs({ { "tanking", tanking }, { "status", status }, { "scaled", scaled }, { "raw", raw }, { "threat", value } }) do
		if issecret(pair[2]) then secretNames[#secretNames + 1] = pair[1] end
	end
	return ("  %s  %s: tanking %s, status %s, scaled %s, raw %s, threat %s   (%s)"):format(unit, name, Show(tanking), Show(status),
		Show(scaled), Show(raw), Show(value), #secretNames == 0 and "none secret" or ("secret: " .. table.concat(secretNames, ", "))),
		true, #secretNames > 0, raw, tanking
end

local function Probe()
	local lines = {}
	local function Add(text) lines[#lines + 1] = text end
	local inInstance, instanceType = IsInInstance()
	local instanceName = GetInstanceInfo()
	local groupKind = IsInRaid() and "raid" or (IsInGroup() and "party" or "none")
	Add(("in combat %s, group %s (%d), instance %s (%s)"):format(InCombatLockdown() and "yes" or "no", groupKind,
		GetNumGroupMembers() or 0, Show(inInstance and instanceType or "none"), Show(inInstance and instanceName or "-")))
	local okCan, can = pcall(UnitCanAttack, "player", "target")
	Add(("  target %s, exists %s, can attack %s, mob token \"target\""):format(Show(UnitName("target")),
		UnitExists("target") and "yes" or "no", okCan and Show(can) or "error"))
	local secrets = C_Secrets or {}
	local okValues, values = pcall(secrets.ShouldUnitThreatValuesBeSecret, "player", "target")
	local okState, state = pcall(secrets.ShouldUnitThreatStateBeSecret, "player", "target")
	Add(("  C_Secrets.ShouldUnitThreatValuesBeSecret(player, target): %s   StateBeSecret: %s"):format(okValues and Show(values) or "missing",
		okState and Show(state) or "missing"))
	local any, anySecret, secretRaw, secretTanking = false, false, nil, nil
	if UnitExists("target") then
		local units, count = GroupUnits()
		for i = 1, count do
			local entry = units[i]
			if UnitExists(entry.unit) then
				local line, got, secret, raw, tanking = ProbeUnit(entry.unit)
				Add(line)
				any = any or got
				if secret then anySecret = true secretRaw, secretTanking = raw, tanking end
			end
		end
		local okSit, situation = pcall(UnitThreatSituation, "player", "target")
		local okLead, lead = pcall(UnitThreatPercentageOfLead, "player", "target")
		Add(("  UnitThreatSituation(player, target) %s \194\183 UnitThreatPercentageOfLead(player, target) %s"):format(
			okSit and Show(situation) or "error", okLead and Show(lead) or "error"))
	end
	if anySecret then
		Add("  engine path: " .. EnginePath(secretRaw, secretTanking))
	else
		Add("  engine path: SetValue(secret) n/a, SetFormattedText n/a (nothing secret to test)")
	end
	local verdict
	if not UnitExists("target") then
		verdict = "none"
		Add("  verdict: none - target a mob in a fight first")
	elseif not any then
		verdict = "hidden"
		Add("  verdict: hidden - the meter stays away")
		-- 2026-10-07, the user's probe solo with a pet: every answer nil, not secret (rulebook "...").
		if not IsInGroup() then Add("  threat values are only given in a group on Forever (nil solo, not secret): run this again in a group fight") end
	elseif anySecret then
		verdict = "secret"
		Add("  verdict: secret - bars through the engine, unsorted, no pull row, no sound")
	else
		verdict = "readable"
		Add("  verdict: readable - full meter")
	end
	-- The threat orb's readings (Modules/UnitFrames/ThreatOrb.lua): its path per unit, the gate trick, the engine pieces;
	-- the ones that need time follow about 0.6 s later in a second block, saved with the rest.
	local record = { at = date and date("%Y-%m-%d %H:%M:%S") or time(), verdict = verdict, lines = lines }
	if ns.ThreatOrb and ns.ThreatOrb.Probe then
		ns.ThreatOrb.Probe(Add, function(later)
			for _, line in ipairs(later) do
				lines[#lines + 1] = line
				DEFAULT_CHAT_FRAME:AddMessage(line)
			end
		end)
	end
	ns.Print("threat probe: " .. lines[1])
	for i = 2, #lines do DEFAULT_CHAT_FRAME:AddMessage(lines[i]) end
	SaveProbe("last", record)
	return verdict, lines
end

-- /spookie threatprobe orb: the orb's readings alone.
local function ProbeOrb()
	if not (ns.ThreatOrb and ns.ThreatOrb.Probe) then ns.Print("the threat orb is not loaded.") return end
	local lines = {}
	local function Add(text) lines[#lines + 1] = text end
	local record = { at = date and date("%Y-%m-%d %H:%M:%S") or time(), lines = lines }
	ns.ThreatOrb.Probe(Add, function(later)
		for _, line in ipairs(later) do
			lines[#lines + 1] = line
			DEFAULT_CHAT_FRAME:AddMessage(line)
		end
	end)
	ns.Print("threat probe (orb): in combat " .. (InCombatLockdown() and "yes" or "no") .. ", group " .. (IsInGroup() and "yes" or "no"))
	for _, line in ipairs(lines) do DEFAULT_CHAT_FRAME:AddMessage(line) end
	SaveProbe("orb", record)
end

local watch
local function Watch()
	if not IsInGroup() then
		ns.Print("threat probe watch needs a group: threat lists other players. Join a party, pull a mob someone else tanks, then /spookie probe threat watch (/spookie probe threat alone works solo).")
		return
	end
	if watch then ns.Print("threat probe watch is already running.") return end
	watch = { list = 0, situation = 0, target = 0, samples = {}, frame = CreateFrame("Frame") }
	watch.frame:RegisterEvent("UNIT_THREAT_LIST_UPDATE")
	watch.frame:RegisterEvent("UNIT_THREAT_SITUATION_UPDATE")
	watch.frame:SetScript("OnEvent", function(_, event, unit)
		if event == "UNIT_THREAT_LIST_UPDATE" then watch.list = watch.list + 1 else watch.situation = watch.situation + 1 end
		if Plain(unit, "string") == "target" then watch.target = watch.target + 1 end
	end)
	ns.Print("threat probe watch: 20 s, one sample a second.")
	local count = 0
	watch.ticker = C_Timer.NewTicker(1, Guard(function()
		count = count + 1
		local letter = "-"
		if UnitExists("target") then
			local tanking, _, _, raw = UnitDetailedThreatSituation("player", "target")
			if type(tanking) == "nil" and type(raw) == "nil" then letter = "h"
			elseif issecret(raw) or issecret(tanking) then letter = "s"
			else letter = "r" end
		end
		watch.samples[#watch.samples + 1] = letter
		if count >= 20 then
			watch.ticker:Cancel()
			watch.frame:UnregisterAllEvents()
			local line = ("threat probe watch: list updates %d, situation updates %d (target %d); per second (r readable, s secret, h hidden, - no target): %s"):format(
				watch.list, watch.situation, watch.target, table.concat(watch.samples))
			ns.Print(line)
			SaveProbe("watch", { at = date and date("%Y-%m-%d %H:%M:%S") or time(), line = line })
			watch = nil
		end
	end), 20)
end

--------------------------------------------------------------------------------
-- Place, Move, module
--------------------------------------------------------------------------------

local function Place()
	meter:ClearAllPoints()
	local db = Settings() -- the self-test's stand-in places the meter before it started
	local point = type(db.point) == "table" and type(db.point[1]) == "number" and type(db.point[2]) == "number" and db.point or DEFAULT_POINT
	meter:SetPoint("TOPLEFT", UIParent, "CENTER", point[1], point[2])
end

local function SavePoint()
	local left, top = meter:GetLeft(), meter:GetTop()
	local cx, cy = UIParent:GetCenter()
	if not (left and top and cx and cy) or issecret(left) or issecret(cx) then return end
	db.point = { math.floor(left - cx + 0.5), math.floor(top - cy + 0.5) }
end

local function Build()
	if meter then return end
	meter = NewMeter(UIParent)
	meter:SetFrameStrata("MEDIUM")
	meter:SetMovable(true)
	meter:SetClampedToScreen(true)
	meter:EnableMouse(false)
	mover = ns.AlertStack.NewMover(meter, "Threat meter", function() return unlocked or testing or shared end, function()
		SavePoint()
		Place()
	end)
end

local function Layout()
	Build()
	Place()
	mover:SetShown(Moving() and not InCombatLockdown())
	Update()
end

local function Refresh(settings)
	db = settings
	events:UnregisterAllEvents()
	WatchThreat(false)
	if db.enabled then
		for _, event in ipairs({ "PLAYER_TARGET_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "GROUP_ROSTER_UPDATE" }) do
			events:RegisterEvent(event)
		end
		if C_EventUtils.IsEventValid("UNIT_PET") then events:RegisterUnitEvent("UNIT_PET", "player") end
	end
	Layout()
	if not db.enabled and meter then HideMeter() end
end

ns.Threat = {
	Meter = function() return meter end,
	PreviewMeter = function() return previewMeter end,
	Render = function(m, data, limit) return Render(m or meter, data, limit) end,
	ShowStandIn = function(opts)
		Build()
		Place()
		ShowMeter()
		return Render(meter, StandInData(opts))
	end,
	HideStandIn = function() if meter then HideMeter() end end,
	Update = Update,
	Schedule = Schedule,
	Warn = Warn,
	Updates = function() return updates end,
	Pending = function() return pending end,
	Watching = function() return threatEvents:IsEventRegistered("UNIT_THREAT_LIST_UPDATE") end,
	Armed = function() return armed end,
	Probe = function(arg)
		if arg == "watch" then Watch() elseif arg == "orb" then ProbeOrb() else Probe() end
	end,
	LastFight = function() local store = SpookieUIDB and type(SpookieUIDB.probe) == "table" and SpookieUIDB.probe.threat return type(store) == "table" and store.lastFight or nil end,
}

ns.RegisterModule(MODULE_ID, {
	group = "Combat",
	title = "Threat meter",
	neutral = { enabled = false },
	defaults = {
		enabled = true,
		show = "group", rows = 6, width = 300, height = 160, rowHeight = 24, background = 100, pullRow = true,
		sound = 567397, warnAt = 90, -- Raid warning (UI/AlertStack.lua SoundChoices)
		point = false, -- false: under the target frame; else { x, y } of its top left from the screen's centre
	},
	-- Lazy start (Core.lua def.Start): the meter is built the first time it is on, never while it stays off.
	Start = function(settings)
		db = settings
		Build()
	end,
	Active = function(settings) return settings.enabled == true end,
	Refresh = Refresh,
})

ns.modules[MODULE_ID].test = {
	Start = function()
		testing = true
		if db then Layout() end
	end,
	Stop = function()
		testing = false
		if db then Layout() end
	end,
	-- The test contract (plan 2026-10-19 Task 7): the stand-in group in the meter, and the meter on screen.
	Shown = function() return (testing and meter ~= nil and meter:IsShown()) and true or false end,
}

-- The one move mode (UI/MoveMode.lua): the meter with its stand-in group, saved as its top left (db.point).
ns.MoveMode.Register("threat", {
	quick = { "show", "width", "height", "background" }, size = "width",
	label = "Threat meter", module = MODULE_ID, keys = { "point" }, default = { DEFAULT_POINT[1] + 110, DEFAULT_POINT[2] - 50 },
	frame = function() if db then Build() end return meter end,
	sample = function(on)
		shared = on and true or false
		if db then Layout() end
	end,
	save = function()
		SavePoint()
		Place()
	end,
})

local function ModuleOn(settings) return settings.enabled end
local function Choices(list)
	local out = {}
	for _, pair in ipairs(list) do out[#out + 1] = { value = pair[1], label = pair[2] } end
	return out
end

local function DrawPreview()
	if not previewMeter then return end
	local data = StandInData()
	table.remove(data.rows, 5)
	table.remove(data.rows, 4)
	previewMeter:Show()
	Render(previewMeter, data, 4)
end

ns.modules[MODULE_ID].page = {
	search = "threat aggro pull meter tank omen warning",
	titleButtons = {
		{ label = function() return unlocked and "Lock" or "Move" end,
			get = function() return unlocked end,
			enabledIf = ModuleOn,
			tip = "Drag the threat meter; a stand-in group shows while you do.", moveMode = true,
			onClick = function()
				if InCombatLockdown() then return end
				unlocked = not unlocked
				if db then Layout() end
			end },
	},
	preview = {
		height = 150,
		Build = function(frame)
			previewMeter = NewMeter(frame)
			previewMeter.autoHeight = true
			previewMeter:SetPoint("TOP", 0, -8)
			local label = Style.Text(frame, 11, "muted")
			label:SetPoint("BOTTOMLEFT", 10, 6)
			label:SetText("Preview: a stand-in group")
		end,
		OnShow = DrawPreview,
		Update = DrawPreview,
	},
	-- The band: only after a group fight where the game gave no threat values at all.
	notice = function()
		local last = ns.Threat.LastFight()
		if type(last) == "table" and last.verdict == "hidden" and last.group then
			return { title = "The game gave no threat values in your last group fight", detail = "The meter stays hidden until it does" }
		end
		return nil
	end,
	footer = "Fills only while a hostile mob is in the fight",
	sections = {
		{ title = "Meter", options = {
			{ key = "show", label = "Show", type = "choice", dependsOn = "enabled",
				choices = Choices({ { "group", "In groups" }, { "always", "Always" } }),
				tip = "In groups: only during a group fight. Always: on screen all the time, solo and out of combat too, filled while you fight." },
			{ key = "rows", label = "Rows", type = "slider", min = 3, max = 10, step = 1, dependsOn = "enabled" },
			{ key = "width", label = "Width", type = "slider", min = 160, max = 600, step = 5, dependsOn = "enabled" },
			{ key = "height", label = "Height", type = "slider", min = 80, max = 400, step = 5, dependsOn = "enabled", tip = "The window's height, as Blizzard's damage meter: the rows that fit show." },
			{ key = "rowHeight", label = "Bar height", type = "slider", min = 12, max = 40, step = 1, dependsOn = "enabled" },
			{ key = "background", label = "Background", type = "slider", min = 0, max = 100, step = 5, unit = "%", dependsOn = "enabled", tip = "The dark window behind the bars." },
			{ key = "pullRow", label = "Pull aggro row", type = "check", dependsOn = "enabled",
				tip = "Where you take the mob: the game's own point for you, 130 % of the tank's threat at range, 110 % in melee. Your pet's value turns red near its own point (pets are in melee: 110 %)." },
		} },
		{ title = "Warning", side = true, options = {
			{ key = "sound", label = "Sound", type = "select", width = 150, dependsOn = "enabled",
				choices = function() return ns.AlertStack.SoundChoices(true) end,
				preview = function() ns.AlertStack.PlaySound(Settings().sound) end },
			-- Not on the sound: the value turns red at this point with the sound on None too (DrawRow).
			{ key = "warnAt", label = "Warn at", type = "slider", min = 50, max = 100, step = 5, unit = "%", enabledIf = ModuleOn,
				tip = "How close to your pull point your value turns red and the sound plays. The sound plays once per crossing, not while you are tanking." },
		} },
	},
}
