-- Professions > Next rank (wave 9 spec section 3, D10): one alert-stack row (key profRank, after talents) for the
-- profession that needs its next rank most - "Train Expert Tailoring" (gold) once skill and level both allow it, or
-- "Tailoring is capped: train Expert" (orange) when skill-ups are being lost. "At the cap" shows only the second. No
-- chat line (one alert stack, wave 1). It leaves calmly (600 ms) when the cap rises; Hide for now and the right-click
-- hide are the stack's own (UI/AlertStack.lua).
--   * Click: the arrow to the nearest trainer of that rank (as Guide me; Sources.Guide, a held detour). The tooltip:
--     rank name, the sentence (gold), cost and level, up to three trainers with zones, the click lines in green.
--   * Events SKILL_LINES_CHANGED, PLAYER_LEVEL_UP, LEARNED_SPELL_IN_SKILL_LINE, coalesced to one pass a second later;
--     nothing per frame. The row goes through Reminders.Put (Modules/QoL/Reminders.lua), so test mode, Move, the
--     samples and "in combat only what matters" are the stack's as for every row.
local _, ns = ...

local P = ns.Professions
local S = ns.ProfessionSources
local Guard = ns.Guard("professions rank alert")
local Reminders = ns.Reminders
local Stack = ns.AlertStack

local RA = {}
ns.ProfessionRankAlert = RA

local KEY = "profRank"
RA.KEY = KEY

local state -- { prof, rank state, capped, text, color } of the row shown, or nil
local hit

-- The professions' states, the one to show first: capped first, then the closest to its cap.
-- profs: P.MyProfessions() (or a test's), mode: "train" / "cap", level.
function RA.Pick(profs, mode, level, opts)
	opts = opts or {}
	local best, bestScore
	for _, prof in ipairs(profs or {}) do
		local info = P.LineInfo(prof.line)
		if info then
			local st = S.RankState(prof, { level = level, side = opts.side, from = opts.from })
			-- Only a rank a trainer of your side teaches (2026-11-09: "Train Artisan First Aid" showed in every town, but
			-- Expert/Artisan First Aid, Cooking and Fishing come from a book or a quest, and no trainer is known for them).
			if st and st.ready and (mode ~= "cap" or st.capped) and st.trainers and #st.trainers > 0 then
				local score = (st.capped and 1000 or 0) + ((prof.cap or 0) > 0 and (prof.skill or 0) / prof.cap * 100 or 0)
				if not bestScore or score > bestScore then best, bestScore = { prof = prof, st = st, info = info }, score end
			end
		end
	end
	if not best then return nil end
	local name, rankName = best.info.name, best.st.rank.name
	if best.st.capped then
		best.text = ("%s is capped: train %s"):format(name, rankName)
		best.color = P.COLOR.ORANGE
	else
		best.text = ("Train %s %s"):format(rankName, name)
		best.color = P.COLOR.NORMAL
	end
	return best
end

-- The row's setting on (0.89.3: no module switch over it any more).
local function RowOn()
	local db = P.DB()
	return db ~= nil and db.rankAlert ~= nil and db.rankAlert ~= "off"
end

local function Icon(info)
	if info and info.icon then return "Interface\\Icons\\" .. info.icon end
	return "Interface\\Icons\\INV_Scroll_03"
end

local function UpdateRow()
	local db = P.DB()
	local mode = db and db.rankAlert or "off"
	-- In town only (a city or an inn, Reminders.InTown): never in the middle of a dungeon (the user, 2026-11-08).
	if mode == "off" or not (Reminders and Reminders.Calm and Reminders.Calm() and Reminders.InTown and Reminders.InTown()) then
		state = nil
		Reminders.Put(KEY, nil)
		return
	end
	state = RA.Pick(P.MyProfessions(), mode, P.Level())
	if not state then Reminders.Put(KEY, nil) return end
	Reminders.Put(KEY, { text = state.text, color = state.color, icon = Icon(state.info), calmLeave = true })
	RA.EnsureHit()
end
RA.UpdateRow = UpdateRow

function RA.State() return state end

--------------------------------------------------------------------------------
-- Tooltip and click
--------------------------------------------------------------------------------

local function Sample()
	return { prof = { line = 197, skill = 131, cap = 150, name = "Tailoring" },
		info = P.LineInfo(197) or { name = "Tailoring", icon = "Trade_Tailoring" },
		st = { rank = { name = "Expert", cap = 225, cost = 4500, level = 20 }, trainers = {} } }
end

function RA.ShowTooltip(owner)
	local s = state
	if Reminders.Forced(KEY) or not s then s = Sample() end
	local rank = s.st.rank
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(("%s %s"):format(rank.name, s.info.name), 1, 1, 1)
	local N = P.COLOR.NORMAL
	GameTooltip:AddLine(("Your %s is %d of %d. %s raises the cap to %d."):format(s.info.name, s.prof.skill or 0, s.prof.cap or 0,
		rank.name, rank.cap or 0), N[1], N[2], N[3], true)
	local W, D, G = P.COLOR.HIGHLIGHT, P.COLOR.DISABLED, P.COLOR.GREEN
	GameTooltip:AddLine(("Costs %s \194\183 needs level %d"):format(P.Money(rank.cost or 0), rank.level or 1), W[1], W[2], W[3])
	local trainers = s.st.trainers or {}
	for i = 1, math.min(3, #trainers) do
		local npc = trainers[i]
		GameTooltip:AddDoubleLine(npc.name, npc.zone or "", W[1], W[2], W[3], D[1], D[2], D[3])
	end
	if trainers[1] and S.HasPlace(trainers[1]) then
		GameTooltip:AddLine("Click: guide me to " .. trainers[1].name, G[1], G[2], G[3])
	end
	GameTooltip:AddLine("Right-click: hide for now", G[1], G[2], G[3])
	GameTooltip:Show()
end

function RA.Click(button)
	if Reminders.Forced(KEY) then return false end -- a sample: nowhere to go
	if button == "RightButton" then
		if Stack and Stack.Dismiss then return Stack.Dismiss(KEY, false) end
		return false
	end
	local trainer = state and state.st.trainers and state.st.trainers[1]
	if not trainer then ns.Print("guide: no trainer of your side is known for this rank.") return false end
	return S.Guide(trainer, state.info.name .. " Trainer")
end

-- Test mode (Professions; menu v3, plan 2026-10-19 Task 12, Professions.lua tests.rank): the row forced to its sample
-- in the alert stack (Reminders.Force: "Train Expert Tailoring", Sample()'s tooltip; a click on it leads nowhere), as
-- the reminders' own samples are; off gives the real answer back. RA.SampleShown: the row on screen.
function RA.SampleRow(on)
	if not (Reminders and Reminders.Force) then return end
	Reminders.Force(KEY, on)
	if on then RA.EnsureHit() end
end
function RA.SampleShown()
	local row = Reminders and Reminders.Forced(KEY) and Stack and Stack.Row and Stack.Row(KEY)
	return (row and row:IsVisible() and not row.leaving) and true or false
end

function RA.EnsureHit()
	local row = Stack and Stack.Row and Stack.Row(KEY)
	if not row or hit then return end
	hit = CreateFrame("Button", nil, row)
	hit:SetAllPoints(row)
	hit:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	hit:SetScript("OnEnter", Guard(function(self) RA.ShowTooltip(self) end))
	hit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	hit:SetScript("OnClick", Guard(function(_, button)
		GameTooltip:Hide()
		RA.Click(button)
	end))
	Stack.WatchHover(hit, KEY) -- after the scripts: the row's Hide for now box shows while the row is pointed at
end
function RA.Hit() return hit end

--------------------------------------------------------------------------------
-- Events: coalesced, one pass a second after the first
--------------------------------------------------------------------------------

-- Hand-rolled on purpose: docs/harness/wave9spec.lua A.5 spies C_Timer.After from this file.
local queued = false
local function Queue()
	if queued then return end
	queued = true
	C_Timer.After(1, Guard(function()
		queued = false
		UpdateRow()
	end))
end
RA.Queue = Queue

local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(Queue))
local EVENTS = { "SKILL_LINES_CHANGED", "PLAYER_LEVEL_UP", "LEARNED_SPELL_IN_SKILL_LINE" }

local function Refresh()
	events:UnregisterAllEvents()
	if RowOn() then
		for _, event in ipairs(EVENTS) do
			if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then events:RegisterEvent(event) end
		end
	end
end
RA.Refresh = Refresh

if Reminders and Reminders.Register then
	Reminders.Register({ keys = { KEY }, update = UpdateRow, refresh = Refresh, on = RowOn })
end
P.Listen("refresh", function()
	Refresh()
	UpdateRow()
	if Reminders and Reminders.Listen then Reminders.Listen() end -- the stack's combat events follow this row too
end)
