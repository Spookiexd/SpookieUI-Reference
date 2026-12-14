-- Training: fixes on top of the imported What's Training? code (Vendor/WhatsTraining), loaded after it.
--   * A rank counts as known when a higher rank of the same spell is known. Theirs only knew this for the spells a
--     class file lists with AddOverriddenSpells. Cache.lua groups every rank by name (AllRanks), but in the order
--     the spells finished loading, so "higher" is judged by the trainer level each rank is cached with.
--   * Spell data arrives one spell at a time at login and each arrival rebuilt everything (hundreds of rebuilds);
--     rebuilds are now gathered into one per frame.

local _, ns = ...
local wt = ns.WT

local function Known(spellId)
	return C_SpellBook.IsSpellInSpellBook(spellId, Enum.SpellBookSpellBank.Player, false)
		or C_SpellBook.IsSpellKnown(spellId, Enum.SpellBookSpellBank.Player)
end

local upstreamPreviouslyLearned = wt.isPreviouslyLearnedAbility
function wt.isPreviouslyLearnedAbility(spellId)
	if upstreamPreviouslyLearned(spellId) then return true end
	local ranks = wt:AllRanks(spellId)
	local own = wt:SpellInfo(spellId)
	if not (ranks and own and own.level) then return false end
	for _, id in ipairs(ranks) do
		local other = wt:SpellInfo(id)
		if id ~= spellId and other and other.level and other.level > own.level and Known(id) then return true end
	end
	return false
end

-- A spell or item the data lists but this client does not have is skipped. Blizzard's ContinueOnSpellLoad /
-- ContinueOnItemLoad error on one ("Usage: NonEmptySpell:ContinueOnLoad", Blizzard_ObjectAPI Spell.lua: IsSpellEmpty is
-- C_Spell.DoesSpellExist), which stopped wt.CacheAll halfway and the Training module with it: a paladin on
-- 2026-11-08 had no Training tabs after each /reload and only the spells cached before that id.
local upstreamCacheSpell = wt.CacheSpell
function wt:CacheSpell(spell, level, done)
	local id = spell and spell.id
	if type(id) ~= "number" or (C_Spell.DoesSpellExist and not C_Spell.DoesSpellExist(id)) then return end
	return upstreamCacheSpell(self, spell, level, done)
end
local upstreamCacheItem = wt.CacheItem
function wt:CacheItem(item, level, done, taughtSpell)
	local id = item and item.itemId
	if type(id) ~= "number" or (C_Item.DoesItemExistByID and not C_Item.DoesItemExistByID(id)) or taughtSpell == nil then return end
	return upstreamCacheItem(self, item, level, done, taughtSpell)
end

local upstreamRebuild = wt.RebuildData
local pending = false
function wt:RebuildData()
	if pending then return end
	pending = true
	RunNextFrame(function()
		pending = false
		upstreamRebuild(wt)
	end)
end

-- Audit 2026-10-08 H6: skill-ups and learned spells rebuild the data (coalesced in the import's wt.QueueRebuild),
-- but only while Training is on: Training.lua's Refresh calls this. Turned back on, one rebuild catches up.
-- Plan 2026-10-12 Task 28: with Training off nothing of theirs runs. The import registers only ADDON_LOADED; every
-- other event of theirs (wt.EVENTS) is registered here while a Training feature is on, and their spell and tome
-- caching (wt.CacheAll) runs the first time one is. Turned on after the login, their login build runs then (their
-- own frame's PLAYER_ENTERING_WORLD script, as at a /reload).
local active = false
local cached, built = false, false
function wt.SetActive(on)
	on = on and true or false
	local frame = wt.eventFrame
	if not frame or on == active then return end
	active = on
	for _, event in ipairs(wt.EVENTS or {}) do
		if on then frame:RegisterEvent(event) else frame:UnregisterEvent(event) end
	end
	-- Hunters: their pet ability reads (Classes/HunterPets.lua; only defined for a hunter), plan 2026-10-12 Task 27.
	if wt.ListenHunterPets then wt.ListenHunterPets(on) end
	if not on then return end
	if not cached and wt.CacheAll then
		cached = true
		wt.CacheAll()
	end
	local afterLogin = ns.Features and ns.Features.SnapshotTaken and ns.Features.SnapshotTaken()
	if not afterLogin then return end -- the login's own PLAYER_ENTERING_WORLD builds
	if not built then
		built = true
		local script = frame:GetScript("OnEvent") -- own frame (the import's event frame, made by SpookieUI)
		if script then script(frame, "PLAYER_ENTERING_WORLD", false, true) end
	elseif wt.QueueRebuild then
		wt.QueueRebuild()
	end
end
-- Their login build ran (the login's PLAYER_ENTERING_WORLD): a later turn-on only rebuilds.
if wt.eventFrame then
	wt.eventFrame:HookScript("OnEvent", function(_, event, isLogin, isReload)
		if event == "PLAYER_ENTERING_WORLD" and (isLogin or isReload) then built = true end
	end)
end
