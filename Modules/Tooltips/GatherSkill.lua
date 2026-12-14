-- Gathering skill on tooltips (Tooltips > Extras, key gatherSkill; idea from the EllesmereUI 10.0.6 study 2026-12-03,
-- written from scratch here). A herb or ore node's tooltip says the skill it needs, and a skinnable corpse's
-- "Skinnable" line the same, in the colour Blizzard gives recipes for your chance of a skill-up:
--   orange under need + 25, yellow under need + 50, green under need + 100, grey beyond; red while you cannot gather it.
-- No profession: the number alone, in the game's own colour.
--
-- Facts:
--   * World object tooltips (Enum.TooltipDataType.Object = 4, live enums 70790) carry no object ID: a node is known by
--     line 1, its name. The game's own requirement line is UNIT_SKINNABLE_HERB "Requires Herbalism" /
--     UNIT_SKINNABLE_ROCK "Requires Mining" (live constants); when the node shows neither, our own line is added.
--   * Corpses: Blizzard's unit tooltip adds UNIT_SKINNABLE_LEATHER "Skinnable" on a skinnable dead creature. The skill
--     it needs is Classic's rule from the creature's level (UnitLevel is plain): level 10 and under 1, 11-20
--     (level - 10) * 10, above 20 level * 5.
--   * The player's skill: GetProfessions / GetProfessionInfo (rank 3rd, skill line 7th return; Herbalism 182, Mining
--     186, Skinning 393 - Modules/Farming/Lists.lua uses the same lines).
--   * Node skills: SpookieUI_Farming's places (CMaNGOS spawns, skill from the client's own tables); the five nodes
--     Classic has that the spawn data lacks (ooze-covered veins, Incendicite, Lesser Bloodstone, Hakkari Thorium) are
--     Classic's values (Classic until disproven).
-- English node names only (SpookieUI is English).

local _, ns = ...

local Plain, Call = ns.Plain, ns.Call
local issecretvalue = issecretvalue or function() return false end

local HERB, MINE, SKIN = 182, 186, 393

local NODES = {
	-- Herbalism
	["Peacebloom"] = { HERB, 1 }, ["Silverleaf"] = { HERB, 1 }, ["Earthroot"] = { HERB, 15 }, ["Mageroyal"] = { HERB, 50 },
	["Briarthorn"] = { HERB, 70 }, ["Stranglekelp"] = { HERB, 85 }, ["Bruiseweed"] = { HERB, 100 },
	["Wild Steelbloom"] = { HERB, 115 }, ["Grave Moss"] = { HERB, 120 }, ["Kingsblood"] = { HERB, 125 },
	["Liferoot"] = { HERB, 150 }, ["Fadeleaf"] = { HERB, 160 }, ["Goldthorn"] = { HERB, 170 },
	["Khadgar's Whisker"] = { HERB, 185 }, ["Wintersbite"] = { HERB, 195 }, ["Firebloom"] = { HERB, 205 },
	["Purple Lotus"] = { HERB, 210 }, ["Arthas' Tears"] = { HERB, 220 }, ["Sungrass"] = { HERB, 230 },
	["Blindweed"] = { HERB, 235 }, ["Ghost Mushroom"] = { HERB, 245 }, ["Gromsblood"] = { HERB, 250 },
	["Golden Sansam"] = { HERB, 260 }, ["Dreamfoil"] = { HERB, 270 }, ["Mountain Silversage"] = { HERB, 280 },
	["Plaguebloom"] = { HERB, 285 }, ["Icecap"] = { HERB, 290 }, ["Black Lotus"] = { HERB, 300 },
	-- Mining
	["Copper Vein"] = { MINE, 1 }, ["Tin Vein"] = { MINE, 65 }, ["Incendicite Mineral Vein"] = { MINE, 65 },
	["Silver Vein"] = { MINE, 75 }, ["Ooze Covered Silver Vein"] = { MINE, 75 }, ["Lesser Bloodstone Deposit"] = { MINE, 75 },
	["Iron Deposit"] = { MINE, 125 }, ["Indurium Mineral Vein"] = { MINE, 150 }, ["Gold Vein"] = { MINE, 155 },
	["Ooze Covered Gold Vein"] = { MINE, 155 }, ["Mithril Deposit"] = { MINE, 175 },
	["Ooze Covered Mithril Deposit"] = { MINE, 175 }, ["Truesilver Deposit"] = { MINE, 230 },
	["Ooze Covered Truesilver Deposit"] = { MINE, 230 }, ["Dark Iron Deposit"] = { MINE, 230 },
	["Small Thorium Vein"] = { MINE, 245 }, ["Ooze Covered Thorium Vein"] = { MINE, 245 },
	["Rich Thorium Vein"] = { MINE, 275 }, ["Ooze Covered Rich Thorium Vein"] = { MINE, 275 },
	["Hakkari Thorium Vein"] = { MINE, 275 },
}

local G = {}
ns.GatherSkill = G

local db -- the tooltips module's settings (G.Refresh)

-- A name as the table keys it: the client may write the apostrophe typographic (U+2019).
local function Key(name)
	return (name:gsub("\226\128\153", "'"))
end

-- The player's rank in a skill line, nil without that profession.
local function Rank(line)
	local list = { Call(GetProfessions) }
	for i = 1, 6 do
		local index = list[i]
		if index then
			local _, _, rank, _, _, _, id = Call(GetProfessionInfo, index)
			if Plain(id) == line then return Plain(rank) end
		end
	end
end
G.Rank = Rank

-- r, g, b for a rank against a need: Blizzard's recipe difficulty colours, red below the need.
local function Odds(rank, need)
	if rank < need then return 1, 0.13, 0.13 end
	local over = rank - need
	if over < 25 then return 1, 0.5, 0.25 end
	if over < 50 then return 1, 1, 0 end
	if over < 100 then return 0.25, 0.75, 0.25 end
	return 0.5, 0.5, 0.5
end
G.Odds = Odds

-- Classic's skinning need for a creature level.
local function SkinNeed(level)
	if level <= 10 then return 1 end
	if level <= 20 then return (level - 10) * 10 end
	return level * 5
end
G.SkinNeed = SkinNeed

-- Our text already on a line: a post-call runs again on a tooltip refresh.
local function Marked(text, need)
	return text:find("(" .. need .. ")", 1, true) ~= nil
end

-- Writes "(need)" after the line that holds want (exact when exact), coloured by the odds. true when a line took it.
local function MarkLine(tooltip, want, exact, need, line)
	for i = 2, tooltip:NumLines() do
		local left = _G["GameTooltipTextLeft" .. i]
		local text = left and Plain((left:GetText()), "string")
		if text and ((exact and text == want) or (not exact and text:find(want, 1, true))) then
			if not Marked(text, need) then left:SetText(text .. " (" .. need .. ")") end
			local rank = Rank(line)
			if rank then left:SetTextColor(Odds(rank, need)) end
			return true
		end
	end
	return false
end

function G.OnObject(tooltip, data)
	if not (db and db.gatherSkill) or tooltip ~= GameTooltip or tooltip:IsForbidden() then return end
	local lines = data and data.lines
	local title = lines and lines[1] and Plain(lines[1].leftText, "string")
	if not title then return end
	local node = NODES[Key(title)]
	if not node then return end
	local line, need = node[1], node[2]
	local word = line == HERB and (UNIT_SKINNABLE_HERB or "Requires Herbalism") or (UNIT_SKINNABLE_ROCK or "Requires Mining")
	local skill = line == HERB and (HERBALISM or "Herbalism") or (MINING or "Mining")
	if MarkLine(tooltip, word, true, need, line) or MarkLine(tooltip, skill, false, need, line) then return end
	-- The game showed no requirement line: our own, "Herbalism 75" in the odds colour (white without the profession).
	local rank = Rank(line)
	local r, g, b = 1, 1, 1
	if rank then r, g, b = Odds(rank, need) end
	tooltip:AddLine(skill .. " " .. need, r, g, b)
end

-- From the Tooltips unit post-call (Tooltips.lua OnUnit): a dead, skinnable creature.
function G.OnUnit(tooltip, unit)
	if not (db and db.gatherSkill) or not unit then return end
	local dead = UnitIsDead(unit)
	if issecretvalue(dead) or not dead then return end
	local level = Plain((UnitLevel(unit)), "number")
	if not level or level < 1 then return end
	MarkLine(tooltip, UNIT_SKINNABLE_LEATHER or "Skinnable", true, SkinNeed(level), SKIN)
end

function G.Refresh(settings) db = settings end

G.NODES = NODES -- for the harness
