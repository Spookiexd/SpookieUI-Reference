-- Dungeon quests as chains (2026-11-24, the user's design: docs/mockups/dungeon-quests-v7, Option A). Shared by the
-- list's chain cards (DungeonsFinder.lua's DrawCards) and the chain page (DungeonsFinderZoom.lua):
--   * a chain's steps, each with its state and whether its work is inside a dungeon;
--   * the step row: one block per step, no gaps; done green, the rest grey; the dungeon portal on a step done inside;
--     a gold edge only on the step in your log; each block has a tooltip and opens the chain page at that step;
--   * the words of a state (the user: say what it means - "Available", "In your log", "Ready for turn-in",
--     "Unlocks after X", "Needs level N", "Done"; never "Now");
--   * a step's actions in the order you do them: pick up, enter, do, leave, turn in - and which one you are on.
local _, ns = ...
local K = ns.DungeonFinderKit
local A, G, S, Guard = K.A, K.G, K.S, K.Guard
local Chains = {}
ns.DungeonFinderChains = Chains

-- The longest chain is 26 steps (Mea Culpa, Lord Valthalak); the row and the page fit 26 (two rows of 13 on the page).
Chains.MAX = 40

local YELLOW = { 1, 1, 0 }

-- Its work is in a dungeon: given there, done there (a target inside) or handed in there.
-- A start with no place of its own that drops or comes with an event (Baron Aquanis, summoned at the Fathom Stone;
-- Zaetar's Spirit after Theradras) is inside the dungeon (report 20261129-031414: "...").
local function PlacelessInside(place)
	return type(place) == "table" and (place.drop or place.event) and not (place.c or place.map or place.mapID) or false
end

local function Inside(quest)
	if not quest then return false end
	if quest.start and (quest.start.inside or PlacelessInside(quest.start)) then return true end
	if quest.finish and quest.finish.inside then return true end
	for _, target in ipairs(quest.targets or {}) do if target.inside then return true end end
	return false
end
Chains.Inside = Inside

-- The dungeon a quest's inside work is in (a place's c is the instance map), else the dungeon shown.
local function DungeonOf(quest, shown)
	local places = { quest and quest.start, quest and quest.finish }
	for _, target in ipairs(quest and quest.targets or {}) do places[#places + 1] = target end
	for _, place in pairs(places) do
		if type(place) == "table" and place.inside and place.c then
			for _, dungeon in ipairs(G.All()) do if dungeon.map == place.c then return dungeon end end
		end
	end
	return shown
end
Chains.DungeonOf = DungeonOf

-- Blackrock Spire is one instance (map 229) with two halves run as two dungeons (the user 2026-12-07, report 203306:
-- "..."). The half is told
-- by the quest's NPCs inside: Data/DungeonMaps.lua puts floor 7 (Upper Blackrock Spire) under Emberseer, Goraluk,
-- The Beast, Drakkisath and Jed, floors 1-6 under the Lower bosses; the bosses it marks place-only are added by name.
local SPIRE_MAP = 229
local SPIRE_HALF = {
	[9816] = "Upper", [10264] = "Upper", [10899] = "Upper", [10339] = "Upper", [10429] = "Upper", [10430] = "Upper",
	[10363] = "Upper", [10509] = "Upper", [16042] = "Upper",
	[9196] = "Lower", [9236] = "Lower", [9237] = "Lower", [10596] = "Lower", [10584] = "Lower", [9736] = "Lower",
	[10220] = "Lower", [10268] = "Lower", [9568] = "Lower", [9596] = "Lower", [9718] = "Lower", [9217] = "Lower",
	[9218] = "Lower", [9219] = "Lower", [10376] = "Lower",
}
-- The other NPCs and objects Blackrock Spire's quests use inside (Data/Dungeons.lua, 2026-12-07); their heights agree:
-- everything Upper stands at z 97 or more, everything Lower at 94 or less.
for id, half in pairs({ [10257] = "Lower", [10299] = "Lower", [10799] = "Lower", [10740] = "Upper", [10372] = "Upper",
	[9818] = "Upper", [10318] = "Upper", [10319] = "Upper" }) do SPIRE_HALF[id] = half end
local SPIRE_OBJECT = { [175334] = "Lower", [175949] = "Lower", [175950] = "Lower", [175382] = "Lower", [175385] = "Lower",
	[179880] = "Upper", [175970] = "Upper" }
-- The dungeon's name for this quest's work: "Lower Blackrock Spire" / "Upper Blackrock Spire" when its NPCs and
-- objects inside are all in one half, else the dungeon's own name.
function Chains.PlaceName(dungeon, quest)
	if not dungeon then return "?" end
	if dungeon.map ~= SPIRE_MAP or type(quest) ~= "table" then return dungeon.name end
	local half
	local places = { quest.start, quest.finish }
	for _, target in ipairs(quest.targets or {}) do places[#places + 1] = target end
	for _, place in pairs(places) do
		local found = type(place) == "table" and place.inside
			and ((place.kind == "npc" and SPIRE_HALF[place.id]) or (place.kind == "object" and SPIRE_OBJECT[place.id]))
		if found then
			if half and half ~= found then return dungeon.name end
			half = found
		end
	end
	return half and (half .. " " .. dungeon.name) or dungeon.name
end

-- G.State's answer in the chain's words: done, turnin (ready for turn-in), active (in your log), available, locked.
local function StepState(key)
	local state = G.State(key)
	if state == "done" or state == "turnin" or state == "active" or state == "available" then return state, state end
	return "locked", state
end

-- { { key, n, state, raw, inside, quest } ... } for a card's chain (K.FullChain: the steps before and after it).
function Chains.Steps(key, known)
	local list = K.FullChain(key, known, Chains.MAX)
	local steps = {}
	for i, step in ipairs(list) do
		local quest = ns.Data.Quests[step]
		local state, raw = StepState(step)
		steps[i] = { key = step, n = i, state = state, raw = raw, inside = Inside(quest), quest = quest }
	end
	return steps
end

-- The step you are on: the first not done, else the last.
function Chains.Current(steps)
	for _, step in ipairs(steps) do if step.state ~= "done" then return step end end
	return steps[#steps]
end

-- The words, their colour and the icon piece of a step's state.
function Chains.Word(step, steps)
	local state = step.state
	if state == "done" then return "Done", A.GREEN, "check" end
	-- A step done outside with the dungeon's part still ahead is a pre-quest: "In your log" read as if the dungeon
	-- quest were (report 20261207-083033, Raptor Horns before Smart Drinks: "..."). Yellow, as the "things to do before you go in" mark above the cards.
	local pre = false
	if steps and not step.inside and (state == "active" or state == "turnin") then
		for i = step.n + 1, #steps do if steps[i].inside then pre = true break end end
	end
	if state == "turnin" then return pre and "Pre-quest: turn in" or "Ready for turn-in", YELLOW, "questTurnin" end
	if state == "active" then
		if pre then return "On pre-quest", YELLOW, "questTurnin", true end
		return "In your log", A.HI, "questTurnin", true
	end
	if state == "available" then return "Available", A.GREEN, "questNormal" end
	local quest = step.quest
	if step.raw == "level" and quest and quest.min then return ("Needs level %d"):format(quest.min), A.GREY, "lock" end
	local before = steps and steps[step.n - 1]
	if before then return "Unlocks after " .. G.Title(before.key), A.GREY, "lock" end
	return (select(2, G.State(step.key))) or "Not open yet", A.GREY, "lock"
end

-- An icon piece on a texture; grey = the in-your-log ? (the gossip ? greyed, as the quest frame draws it).
function Chains.SetIcon(texture, piece, grey)
	A.Set(texture, piece)
	if grey and texture.SetDesaturated then texture:SetDesaturated(true) end
end

-- An NPC's id by its exact name, for its model when the data names it only (Forever.lua's givers, 2026-11-24: "why
-- are you not showing the character model" - Chemist Fuely): the quest targets' and the available quests' name lists.
local idByName = {}
function Chains.NpcIdByName(name)
	if type(name) ~= "string" or name == "" then return nil end
	local known = idByName[name]
	if known ~= nil then return known or nil end
	local plain = name:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
	local targets = ns.Data.QuestTargets and ns.Data.QuestTargets.npcs
	local id = type(targets) == "string" and targets:match("\n(%d+):" .. plain .. "\n")
	if not id then
		local names = ns.Data.AvailableQuests and ns.Data.AvailableQuests.names
		id = type(names) == "string" and names:match("\nn(%d+):" .. plain .. "\n")
	end
	id = id and tonumber(id) or false
	idByName[name] = id
	return id or nil
end

-- The step colours (2026-11-24: "make the green less intense, more like a green overlay, fade them out a bit; the
-- locked ones need a lock icon and a little dark fade").
Chains.FILL = {
	done = { 0.25, 0.75, 0.25, 0.28 },
	open = { 0.75, 0.7, 0.63, 0.22 },
	locked = { 0, 0, 0, 0.42 },
}

--------------------------------------------------------------------------------
-- The step row
--------------------------------------------------------------------------------

local BLOCK_W, BLOCK_H, GAP = 16, 14, 2
Chains.BLOCK_W, Chains.BLOCK_H = BLOCK_W, BLOCK_H

local function Edge(block)
	local edges = {}
	for i = 1, 4 do
		local line = block:CreateTexture(nil, "OVERLAY")
		line:SetColorTexture(1, 0.82, 0, 1)
		edges[i] = line
	end
	edges[1]:SetPoint("TOPLEFT") edges[1]:SetPoint("TOPRIGHT") edges[1]:SetHeight(1)
	edges[2]:SetPoint("BOTTOMLEFT") edges[2]:SetPoint("BOTTOMRIGHT") edges[2]:SetHeight(1)
	edges[3]:SetPoint("TOPLEFT") edges[3]:SetPoint("BOTTOMLEFT") edges[3]:SetWidth(1)
	edges[4]:SetPoint("TOPRIGHT") edges[4]:SetPoint("BOTTOMRIGHT") edges[4]:SetWidth(1)
	return edges
end

local function SetEdge(edges, r, g, b, a)
	for _, line in ipairs(edges) do
		if r then line:SetColorTexture(r, g, b, a or 1) line:Show() else line:Hide() end
	end
end

-- The tooltip of a block (the user, 2026-11-24): the quest, "...", its state with its icon, inside,
-- "Click to open the chain".
function Chains.StepTip(owner, step, steps, chainTitle, clickText)
	local tip = GameTooltip
	tip:SetOwner(owner, "ANCHOR_RIGHT")
	tip:SetText(G.Title(step.key), 1, 1, 1)
	tip:AddLine(("Step %d of %d · %s"):format(step.n, #steps, chainTitle or ""), 0.62, 0.62, 0.62)
	local word, color, piece = Chains.Word(step, steps)
	local mark = piece == "lock" and CreateAtlasMarkup and CreateAtlasMarkup("LFG-lock", 12, 14) or ""
	tip:AddLine((mark ~= "" and (mark .. " ") or "") .. word, color[1], color[2], color[3], true)
	if step.inside then
		local dungeon = DungeonOf(step.quest, nil)
		local portal = CreateAtlasMarkup and CreateAtlasMarkup("Dungeon", 14, 14) or ""
		tip:AddLine(portal .. " Inside " .. (dungeon and Chains.PlaceName(dungeon, step.quest) or "the dungeon"), 1, 1, 1)
	end
	if clickText then tip:AddLine(clickText, 0.25, 1, 0.25) end
	tip:Show()
end

-- A row of blocks on parent; bar.onClick(step) and bar.onTip(block, step) set by the owner.
function Chains.NewBar(parent)
	local bar = CreateFrame("Frame", nil, parent)
	bar:SetSize(1, BLOCK_H)
	bar.blocks = {}
	return bar
end

local function NewBlock(bar)
	local block = CreateFrame("Button", nil, bar)
	block:SetSize(BLOCK_W, BLOCK_H)
	block.fill = block:CreateTexture(nil, "BACKGROUND")
	block.fill:SetAllPoints()
	block.portal = A.Texture(block, "ARTWORK", "dungeon")
	block.portal:SetPoint("CENTER")
	block.lock = A.Texture(block, "ARTWORK", "lock")
	block.lock:SetPoint("CENTER")
	block.lock:SetAlpha(0.6)
	-- the quest ? on the step you are on (2026-11-24: "show question marks if ready for turn-in" / "if in your log")
	block.mark = A.Texture(block, "OVERLAY", "questTurnin")
	block.mark:SetPoint("CENTER")
	block.edges = Edge(block)
	block.hover = Edge(block)
	SetEdge(block.hover, nil)
	block:RegisterForClicks("LeftButtonUp")
	block:SetScript("OnEnter", function(self)
		SetEdge(self.hover, 1, 1, 1, 0.9)
		if bar.onTip and self.step then bar.onTip(self, self.step) end
	end)
	block:SetScript("OnLeave", function(self)
		SetEdge(self.hover, nil)
		A.HideTip(self)
	end)
	block:SetScript("OnClick", Guard(function(self) if bar.onClick and self.step then bar.onClick(self.step) end end))
	return block
end

-- Draws the steps; blocks narrow (to 8) only when the chain does not fit maxW. Returns the row's width.
function Chains.DrawBar(bar, steps, maxW)
	local n = #steps
	local w = math.max(8, math.min(BLOCK_W, math.floor(((maxW or 400) - (n - 1) * GAP) / math.max(1, n))))
	for i, step in ipairs(steps) do
		local block = bar.blocks[i] or NewBlock(bar)
		bar.blocks[i] = block
		block.step = step
		block:SetSize(w, BLOCK_H)
		block:ClearAllPoints()
		block:SetPoint("TOPLEFT", (i - 1) * (w + GAP), 0)
		local fill = Chains.FILL[step.state == "done" and "done" or step.state == "locked" and "locked" or "open"]
		block.fill:SetColorTexture(fill[1], fill[2], fill[3], fill[4])
		-- locked: the lock (60%), the portal small in its corner; else the portal in the middle
		local locked = step.state == "locked"
		local picked = step.state == "active" or step.state == "turnin"
		block.lock:SetShown(locked)
		block.lock:SetSize(math.min(9, w - 2), math.min(11, BLOCK_H - 2))
		-- picked: the ? in the middle (yellow = ready for turn-in, grey = in your log), the portal small in its corner
		block.mark:SetShown(picked)
		if picked then
			Chains.SetIcon(block.mark, "questTurnin", step.state == "active")
			block.mark:SetSize(math.min(9, w - 2), math.min(12, BLOCK_H - 2))
		end
		block.portal:ClearAllPoints()
		if locked or picked then
			block.portal:SetSize(8, 8)
			block.portal:SetPoint("TOPRIGHT", 1, 1)
		else
			local z = math.min(BLOCK_H, w) + 2
			block.portal:SetSize(z, z)
			block.portal:SetPoint("CENTER")
		end
		block.portal:SetShown(step.inside and not ((locked or picked) and w < 12))
		if picked then SetEdge(block.edges, 1, 0.82, 0, 1) else SetEdge(block.edges, nil) end
		block:Show()
	end
	for i = n + 1, #bar.blocks do bar.blocks[i]:Hide() end
	local width = n > 0 and (n * w + (n - 1) * GAP) or 1
	bar:SetWidth(width)
	return width
end

--------------------------------------------------------------------------------
-- A step's actions
--------------------------------------------------------------------------------

local function Where(place)
	if not place then return "" end
	if place.inside then return ", inside" end
	local zone = K.ZoneOf(place)
	return zone and (", " .. zone) or ""
end

-- Standing in that dungeon now: the game's own word for the instance you are in (GetInstanceInfo - its instance id,
-- else its name; a dungeon or a raid).
local function InsideNow(dungeon)
	if not (type(dungeon) == "table" and GetInstanceInfo) then return false end
	local ok, name, kind, _, _, _, _, _, instanceID = pcall(GetInstanceInfo)
	if not ok or issecretvalue(kind) or not (kind == "party" or kind == "raid") then return false end
	if not issecretvalue(instanceID) and instanceID ~= nil and dungeon.map == instanceID then return true end
	return not issecretvalue(name) and type(name) == "string" and dungeon.name == name
end

-- { acts = { { kind, icon, text, who (a place), grey } ... }, next = the index you are on (nil: not this step yet) }.
-- kind: pick, enter, do, leave, hand. The dungeon is the one the step's inside work is in.
-- 0.99.512 (report 20261213-093837: "..." - Testing an Enemy's Strength ready for turn-in, the player back in Orgrimmar, the page
-- still on "Leave Ragefire Chasm" with the map on the dungeon's door): which act you are on follows where you stand.
-- Ready for turn-in and not in the dungeon: "Leave" is done, you are on the turn-in. In the log and already in
-- the dungeon: "Enter" is done, you are on the work.
function Chains.Actions(step, steps, shown)
	local quest, key = step.quest or {}, step.key
	local dungeon = step.inside and DungeonOf(quest, shown) or nil
	local start, finish = quest.start, quest.finish
	local acts = {}
	-- A drop or event inside with no place of its own: go in first, and say where it drops
	local placeless = dungeon and PlacelessInside(start)
	local before0 = steps[step.n - 1]
	if placeless and not (before0 and before0.inside and DungeonOf(before0.quest, nil) == dungeon and before0.quest.finish and before0.quest.finish.inside) then
		acts[#acts + 1] = { kind = "enter", piece = "dungeon", text = "Enter " .. Chains.PlaceName(dungeon, quest), dungeon = dungeon }
	end
	-- Pick up
	if start then
		if start.kind == "item" then acts[#acts + 1] = { kind = "pick", piece = "questNormal", text = "Loot " .. (start.name or "the item") .. (start.inside and ", inside" or ""), who = start }
		elseif start.drop then acts[#acts + 1] = { kind = "pick", piece = "questNormal", text = "Drops from " .. (start.name or "?") .. (placeless and (", inside " .. Chains.PlaceName(dungeon, quest)) or Where(start)), who = start }
		else acts[#acts + 1] = { kind = "pick", piece = "questNormal", text = "Pick up from " .. (start.name or "?") .. Where(start), who = start } end
	end
	-- Enter: the work is inside and you are not already in there (given outside, or the step before ended outside)
	local before = steps[step.n - 1]
	local fromInside = start and (start.inside or placeless)
	if dungeon and not fromInside then
		local again = false
		for i = 1, step.n - 1 do
			local s = steps[i]
			if s.inside and DungeonOf(s.quest, nil) == dungeon then again = true end
		end
		acts[#acts + 1] = { kind = "enter", piece = "dungeon", text = "Enter " .. Chains.PlaceName(dungeon, quest) .. (again and " again" or ""), dungeon = dungeon }
	end
	-- Do: the log's objectives when it is in the log, else the quest's own goal line
	local doText
	local id = G.QuestID(key)
	if (step.state == "active" or step.state == "turnin") and type(id) == "number" and C_QuestLog.GetQuestObjectives then
		local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, id)
		if ok and type(objectives) == "table" and not issecretvalue(objectives) then
			local parts = {}
			for _, objective in ipairs(objectives) do
				if type(objective.text) == "string" and not issecretvalue(objective.text) and objective.text ~= "" then parts[#parts + 1] = objective.text end
			end
			if #parts > 0 then doText = table.concat(parts, " · ") end
		end
	end
	if not doText and quest.goal then doText = quest.goal:match("^(.-[%.!])%s") or quest.goal end
	local target = quest.targets and quest.targets[1]
	if doText then acts[#acts + 1] = { kind = "do", piece = "questTurnin", grey = true, text = doText, who = target } end
	-- Leave: the work was inside and the hand-in is outside
	if dungeon and finish and not finish.inside then
		acts[#acts + 1] = { kind = "leave", piece = "dungeon", text = "Leave " .. Chains.PlaceName(dungeon, quest), dungeon = dungeon }
	end
	-- Turn in
	if finish then acts[#acts + 1] = { kind = "hand", piece = "questTurnin", text = "Turn in to " .. (finish.name or "?") .. Where(finish), who = finish } end
	-- Where you are
	local nextAt
	local function First(kinds)
		for i, act in ipairs(acts) do if kinds[act.kind] then return i end end
	end
	if step.state == "available" then nextAt = 1
	elseif step.state == "active" then
		nextAt = (InsideNow(dungeon) and First({ ["do"] = true })) or First({ enter = true, ["do"] = true }) or First({ hand = true })
	elseif step.state == "turnin" then
		nextAt = (not InsideNow(dungeon) and First({ hand = true })) or First({ leave = true, hand = true })
	end
	if step.state == "done" then nextAt = #acts + 1 end
	return { acts = acts, next = nextAt }
end

return Chains
