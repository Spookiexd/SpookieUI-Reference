-- /spookie rangeprobe: every range check's raw answer for the current target, to verify the swing timer's distance
-- brackets in the game. Read only. Moved out of SwingTimer.lua (0.98.8: that file's main chunk was at 199 of Lua's 200
-- locals); it reads the checks through ns.SwingTimer.ProbeParts, exactly as the readout asks them, and is loaded right
-- after SwingTimer.lua (SpookieUI.toc).
local _, ns = ...

local ST = ns.SwingTimer
if not ST then return end

local function Show(value)
	if issecretvalue(value) then return "<secret>" end
	return tostring(value)
end

function ST.RangeProbe()
	local K = ST.ProbeParts
	local P = ns.Print
	local ok, exists = pcall(UnitExists, "target")
	if not ok then exists = "error" end
	P(("range probe: target %s, in combat %s, item checks blocked in combat %s"):format(Show(exists), tostring(K.InCombat()), tostring(K.BlockedInCombat())))
	local okInfo, info = pcall(C_Spell.GetSpellInfo, K.AUTO_SHOT)
	if okInfo and type(info) == "table" then
		P(("  Auto Shot GetSpellInfo(75): minRange %s, maxRange %s"):format(Show(info.minRange), Show(info.maxRange)))
	else
		P("  Auto Shot GetSpellInfo(75): no info")
	end
	if C_SwingTimer and C_SwingTimer.IsTargetWithinSwingRange and Enum.PlayerSwingType then
		for _, kind in ipairs({ "MainHand", "Ranged" }) do
			local okSwing, value = pcall(C_SwingTimer.IsTargetWithinSwingRange, Enum.PlayerSwingType[kind])
			P(("  IsTargetWithinSwingRange(%s): %s, secret %s"):format(kind, okSwing and Show(value) or "error", tostring(okSwing and issecretvalue(value))))
		end
	end
	for _, spell in ipairs({ K.MELEE_SPELLS[1], K.MELEE_SPELLS[2], K.AUTO_SHOT }) do
		local okSpell, value = pcall(C_Spell.IsSpellInRange, spell, "target")
		P(("  IsSpellInRange(%d): %s, secret %s"):format(spell, okSpell and Show(value) or "error", tostring(okSpell and issecretvalue(value))))
	end
	local okAttack, canAttack = pcall(UnitCanAttack, "player", "target")
	local attackable = K.Attackable()
	local friendly = not attackable
	P(("  UnitCanAttack: %s -> %s list"):format(okAttack and Show(canAttack) or "error", friendly and "friendly" or "hostile"))
	if friendly and K.FriendlyBlocked() then
		-- Never asked: the game restricts item and interact checks on such a target in combat.
		P("  friendly list skipped in combat: no item or interact check is called, the distance text is hidden")
		return
	end
	local function Answer(check) return K.LiveAnswer(check, attackable) end
	local Yards = K.Yards
	for _, check in ipairs(friendly and K.FRIENDLY_CHECKS or K.SortedChecks()) do
		local value = Answer(check)
		local cached = ""
		if check.kind == "item" then
			local okCached, isCached = pcall(C_Item.IsItemDataCachedByID, check.id)
			cached = (", cached %s"):format(okCached and Show(isCached) or "?")
		end
		P(("  %s yd  %s: %s, secret %s%s"):format(Yards(check.yards), check.label, Show(value), tostring(issecretvalue(value)), cached))
	end
	local reading = K.Sample(Answer, friendly)
	local list = reading.list
	P(("  bracket (%s list): %s (beyond %s, within %s), tone %s, dead zone %s%s"):format(friendly and "friendly" or "hostile",
		tostring(reading.text), reading.lo and Yards(list[reading.lo].yards) or "-", reading.hi and Yards(list[reading.hi].yards) or "-",
		reading.tone, tostring(reading.deadZone), type(reading.deadZoneSecret) ~= "nil" and " (secret)" or ""))
end
