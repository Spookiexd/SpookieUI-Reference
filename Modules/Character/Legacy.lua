-- The account's Legacy perks (WoW: Forever's Legacy system, three trait trees) read for the numbers they change:
--   Frequent Flier   flights 50% cheaper, the flight 20% faster   -> Modules/Guide/Route.lua scales estimated flight times
--   Reagent Economy  no vendor reagent costs                       -> Modules/QoL/RestockLevel.lua buys no class reagents
-- (Perk effects: warcrafttavern.com/forever/news/legacy-tree-rewards-in-world-of-warcraft-forever, 2026-09-13;
-- icy-veins.com/wow-forever/news/everything-on-the-wow-forever-legacy-system-account-wide-progression/, 2026-09-23.)
--
-- How it is read, the way Blizzard's own Legacy pane does it (Blizzard_LegacySystem/Blizzard_LegacyTree.lua,
-- Blizzard_LegacySystemUtil.lua): the tree ids are Constants.LegacyConsts LEGACY_TREE_PROFESSIONS_ID 1187,
-- LEGACY_TREE_ADVENTURE_ID 1188, LEGACY_TREE_PROGRESSION_ID 1189 (LegacyConstantsDocumentation.lua);
-- C_Traits.GetConfigIDByTreeID(tree) -> config, C_Traits.GetTreeNodes(tree) -> nodes, C_Traits.GetNodeInfo(config,
-- node) -> activeRank / activeEntry, C_Traits.GetEntryInfo(config, entry) -> definitionID, C_Traits.GetDefinitionInfo
-- (definition) -> overrideName / spellID (all six in the live dump, references/live/idle/namespaces.txt). Read only.
--
-- Seen working in the game (the user's /spookie legacyprobe, 2026-11-11, build 70888): 27 nodes in the three trees, all
-- 27 named, a learned perk read with its rank (Thrill of Adventure 3/5); Frequent Flier is node 110300, spell 1225490,
-- Reagent Economy node 110309, spell 1225503 (both rank 0/1 there). Until 0.99.88 Legacy.Has answered false on an
-- account where the probe had never run (SpookieUIDB.probe.legacy.confirmed), which was every account but ours; since
-- 0.99.89 it reads the trees itself. A perk is found by its name or, where the client names it otherwise, by its
-- spell. Not measured: what a learned perk changes in the game (the two articles above).

local _, ns = ...

local Legacy = {}
ns.Legacy = Legacy

local TREES = { 1187, 1188, 1189 } -- Professions, Adventure, Progression (fallback when Constants.LegacyConsts is missing)
local NAMES = { [1187] = "Professions", [1188] = "Adventure", [1189] = "Progression" }

local Plain = ns.Plain

-- fn(...)'s first result when it is not a secret, else nil (missing, throws or secret).
local function CallPlain(fn, ...)
	return Plain((ns.Call(fn, ...)))
end

local function TreeIDs()
	local c = Constants and Constants.LegacyConsts
	if type(c) == "table" and type(c.LEGACY_TREE_PROFESSIONS_ID) == "number" and type(c.LEGACY_TREE_ADVENTURE_ID) == "number"
		and type(c.LEGACY_TREE_PROGRESSION_ID) == "number" then
		return { c.LEGACY_TREE_PROFESSIONS_ID, c.LEGACY_TREE_ADVENTURE_ID, c.LEGACY_TREE_PROGRESSION_ID }
	end
	return TREES
end

local function Store()
	if type(SpookieUIDB) ~= "table" then return nil end
	SpookieUIDB.probe = type(SpookieUIDB.probe) == "table" and SpookieUIDB.probe or {}
	SpookieUIDB.probe.legacy = type(SpookieUIDB.probe.legacy) == "table" and SpookieUIDB.probe.legacy or {}
	return SpookieUIDB.probe.legacy
end

-- Every node of the three trees: { tree, node, rank, maxRank, name, spell, definition }.
local function ReadAll()
	local out = {}
	if not (C_Traits and C_Traits.GetConfigIDByTreeID and C_Traits.GetTreeNodes and C_Traits.GetNodeInfo) then return out, "no C_Traits" end
	for _, tree in ipairs(TreeIDs()) do
		local config = CallPlain(C_Traits.GetConfigIDByTreeID, tree)
		local nodes = config and CallPlain(C_Traits.GetTreeNodes, tree)
		for _, node in ipairs(type(nodes) == "table" and nodes or {}) do
			local info = CallPlain(C_Traits.GetNodeInfo, config, node)
			if type(info) == "table" then
				local entry = type(info.activeEntry) == "table" and Plain(info.activeEntry.entryID)
					or (type(info.entryIDs) == "table" and Plain(info.entryIDs[1]))
				local entryInfo = entry and CallPlain(C_Traits.GetEntryInfo, config, entry)
				local definition = type(entryInfo) == "table" and Plain(entryInfo.definitionID) or nil
				local def = definition and CallPlain(C_Traits.GetDefinitionInfo, definition)
				local spell = type(def) == "table" and Plain(def.spellID) or nil
				local name = type(def) == "table" and Plain(def.overrideName) or nil
				if (not name or name == "") and spell and C_Spell and C_Spell.GetSpellName then name = CallPlain(C_Spell.GetSpellName, spell) end
				out[#out + 1] = { tree = tree, node = node, rank = tonumber(Plain(info.activeRank) or Plain(info.ranksPurchased)) or 0,
					maxRank = tonumber(Plain(info.maxRanks)) or 0, name = type(name) == "string" and name or nil, spell = spell, definition = definition }
			end
		end
	end
	return out
end

-- The two perks' spells (the probe output above): a name asked for is also looked up by its spell.
local SPELLS = { ["frequent flier"] = 1225490, ["reagent economy"] = 1225503 }

local cache, cacheAt
local function Perks()
	local now = GetTime and GetTime() or 0
	if cache and cacheAt and now - cacheAt < 30 then return cache end
	cache, cacheAt = {}, now
	for _, row in ipairs((ReadAll())) do
		if row.rank > 0 then
			if row.name then cache[row.name:lower()] = row.rank end
			cache[row.node] = row.rank
			if row.spell then cache[row.spell] = row.rank end
		end
	end
	return cache
end

-- Whether /spookie legacyprobe has found named perks in the trees on this account (the probe's own closing line;
-- Legacy.Has no longer waits for it).
function Legacy.Confirmed()
	local probe = type(SpookieUIDB) == "table" and SpookieUIDB.probe
	local s = type(probe) == "table" and probe.legacy
	return type(s) == "table" and s.confirmed == true
end

-- A perk learned or refunded (TRAIT_CONFIG_UPDATED) forgets the cached reading. Listened to from the first question
-- that reads the trees (plan 2026-10-12 Task 27): until then nothing is cached.
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function() Legacy.Forget() end)

-- Legacy.Has("Frequent Flier") or Legacy.Has(nodeID / spellID): the perk's rank when learned, else false.
function Legacy.Has(perk)
	if perk == nil then return false end
	if not events:IsEventRegistered("TRAIT_CONFIG_UPDATED") then events:RegisterEvent("TRAIT_CONFIG_UPDATED") end
	local key = type(perk) == "string" and perk:lower() or perk
	local perks = Perks()
	local rank = perks[key] or (SPELLS[key] and perks[SPELLS[key]])
	return rank and rank > 0 and rank or false
end

-- Forget the cached reading (a perk learned or refunded: TRAIT_CONFIG_UPDATED).
function Legacy.Forget() cache, cacheAt = nil, nil end

-- /spookie legacyprobe: every node of the three trees, learned ones marked, for a bug report.
function Legacy.Probe()
	local print = ns.Print or print
	local rows, why = ReadAll()
	local s = Store()
	if why then print("Legacy: " .. why .. " - Legacy perks stay off.") return end
	local named, learned = 0, 0
	local byTree = {}
	for _, row in ipairs(rows) do
		byTree[row.tree] = (byTree[row.tree] or 0) + 1
		if row.name then named = named + 1 end
		if row.rank > 0 then learned = learned + 1 end
	end
	for _, tree in ipairs(TreeIDs()) do
		print(("Legacy tree %d (%s): %d nodes, config %s"):format(tree, NAMES[tree] or "?", byTree[tree] or 0, tostring(CallPlain(C_Traits.GetConfigIDByTreeID, tree))))
	end
	for _, row in ipairs(rows) do
		if row.rank > 0 or row.name == "Frequent Flier" or row.name == "Reagent Economy" then
			print(("  %s node %d: %s rank %d/%d (spell %s)"):format(NAMES[row.tree] or row.tree, row.node, row.name or "?", row.rank, row.maxRank, tostring(row.spell)))
		end
	end
	if s then
		s.at = date and date("%Y-%m-%d %H:%M") or nil
		s.nodes, s.named, s.learned = #rows, named, learned
		s.confirmed = #rows > 0 and named > 0
		s.rows = {}
		for _, row in ipairs(rows) do s.rows[#s.rows + 1] = ("%d:%d:%s:%d/%d:%s"):format(row.tree, row.node, row.name or "?", row.rank, row.maxRank, tostring(row.spell)) end
	end
	Legacy.Forget()
	print(("Legacy: %d nodes, %d named, %d learned. Frequent Flier %s, Reagent Economy %s. Perk effects are %s."):format(#rows, named, learned,
		Legacy.Has("Frequent Flier") and "learned" or "not learned", Legacy.Has("Reagent Economy") and "learned" or "not learned",
		Legacy.Confirmed() and "on" or "off (nothing readable here)"))
end
