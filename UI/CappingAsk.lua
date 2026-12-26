-- Capping's enemy list: asked once (the user, 2026-12-23: "..."). Kept for the account: rec.cappingEnemies = true / false, "asked" while the question stands or was closed
-- with Esc (the list stays as it is). Off in Capping until then. Once answered nothing here listens to anything.

local _, ns = ...

local Guard = ns.Guard("capping question")
local AP = ns.AddonProfiles
local WAIT = 3

local Ask = {}
ns.CappingAsk = Ask

local enemyWatch

local function AskEnemies(try)
	local rec, cap = AP.Record(), AP.Capping()
	if not (rec and cap) or rec.cappingEnemies ~= nil then return end
	local _, kind = GetInstanceInfo()
	if kind ~= "pvp" then return end -- left again: the next battleground asks
	if AP.InTheWay() then
		if try < 60 then C_Timer.After(WAIT, Guard(function() AskEnemies(try + 1) end)) end
		return
	end
	enemyWatch:UnregisterAllEvents()
	if cap.db.profile.enemiesEnabled then rec.cappingEnemies = true return end -- turned on by hand already
	rec.cappingEnemies = "asked"
	local function Answer(on)
		rec.cappingEnemies = on
		cap.db.profile.enemiesEnabled = on
		if on and cap.UpdateEnemiesProfile then
			-- (its buttons are secure: a fight that began since waits for its end)
			if InCombatLockdown() then
				enemyWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
			else
				cap.UpdateEnemiesProfile()
			end
		end
	end
	ns.Setup.Notice({
		title = "Show the enemy players?",
		text = "A list of the other team. Click a name to target that player.",
		button = "Show", onButton = Guard(function() Answer(true) end),
		other = "No", onOther = Guard(function() Answer(false) end),
	})
end

function Ask.Watch()
	local rec = AP.Capping() and AP.Record()
	if not rec or rec.cappingEnemies ~= nil or not (ns.Setup and ns.Setup.Notice) then
		if enemyWatch then enemyWatch:UnregisterEvent("PLAYER_ENTERING_WORLD") end
		return
	end
	if not enemyWatch then
		enemyWatch = CreateFrame("Frame")
		enemyWatch:SetScript("OnEvent", Guard(function(self, event)
			if event == "PLAYER_REGEN_ENABLED" then
				self:UnregisterEvent(event)
				local cap = AP.Capping()
				if cap and cap.UpdateEnemiesProfile then cap.UpdateEnemiesProfile() end
				return
			end
			local _, kind = GetInstanceInfo()
			if kind == "pvp" then C_Timer.After(WAIT, Guard(function() AskEnemies(1) end)) end
		end))
	end
	enemyWatch:RegisterEvent("PLAYER_ENTERING_WORLD")
end
