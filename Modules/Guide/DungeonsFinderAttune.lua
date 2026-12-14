-- A raid's attunement (0.99.383; the user, 2026-12-04, report 20261204-064907: "..." - the pointer on the right end of Onyxia's Lair's banner): in Group finder > Dungeon quests, on the page
-- of a raid that asks for one (Data/Attunements.lua; Onyxia's Lair: the Drakefire Amulet):
--   * a button on the banner's right end, only there: the lock and "Not attuned", or the tick and "Attuned"; its
--     tooltip says what the raid asks for and the step you are on;
--   * a click puts the guide in the raid page's place: the chain page of Dungeon quests (DungeonsFinderZoom.lua, the
--     design the user approved 2026-11-24) for this side's quests in the order you do them - a tile per step, ticked as
--     they are done, opened on the step you are on, what you do top to bottom, who and where, the rewards - with a Tip
--     under the step where there is something to know; "Guide this chain" points the arrow at what you do next;
--   * with the last quest done (or the key in your bags) the page's heading is "This character is attuned for <raid>".
-- A click on the button again, or Back, brings the raid's page back. Nothing is kept between sessions.
-- Off = free: nothing is made until a raid page with an attunement is drawn; no events of its own (the panel's redraw
-- on quest changes draws it again).
local _, ns = ...
local K = ns.DungeonFinderKit
local A, S, G, Guard = K.A, K.S, K.G, K.Guard
local Att = {}
ns.DungeonFinderAttune = Att

local BUTTON_W, BUTTON_RIGHT = 132, 14
Att.BUTTON_W = BUTTON_W

local function Side()
	local side = UnitFactionGroup and UnitFactionGroup("player")
	return (side == "Horde" or side == "Alliance") and side or nil
end

-- The attunement of a special page ("raid:<key>") for this character's side: { key, data, chain }, or nil.
function Att.For(special)
	local key = type(special) == "string" and special:match("^raid:(.+)$")
	local data = key and ns.Data.Attunements and ns.Data.Attunements[key]
	local side = Side()
	local chain = data and side and data.chains and data.chains[side]
	if not (chain and #chain > 0) then return nil end
	for _, id in ipairs(chain) do if not ns.Data.Quests[id] then return nil end end
	return { key = key, data = data, chain = chain }
end

local function Flagged(id)
	return C_QuestLog.IsQuestFlaggedCompleted and ns.Plain(ns.Call(C_QuestLog.IsQuestFlaggedCompleted, id), "boolean") == true
end
local function OnQuest(id)
	return C_QuestLog.IsOnQuest and ns.Plain(ns.Call(C_QuestLog.IsOnQuest, id), "boolean") == true
end

-- The steps with their states (DungeonsFinderChains.lua's). A step's second quest (data.also) counts as the step: done
-- or in the log through it, and the step after it then stands open though its own rule names the first quest.
function Att.Steps(att)
	local Chains = ns.DungeonFinderChains
	local steps = Chains.Steps(att.chain[#att.chain], att.chain)
	for i = #steps, #att.chain + 1, -1 do steps[i] = nil end
	local through
	for _, step in ipairs(steps) do
		if through and step.state == "locked" and step.raw ~= "level" then step.state, step.raw = "available", "available" end
		through = nil
		local other = att.data.also and att.data.also[step.key]
		if other and step.state ~= "done" then
			if Flagged(other) then
				step.state, step.raw = "done", "done"
				through = true
			elseif OnQuest(other) then
				step.state, step.raw = "active", "active"
			end
		end
	end
	-- A step with a later step done is behind you too: the chain is walked in order, and the client's answer for a
	-- quest in between can be missing (a quest it does not know reads "not open"). Not among steps given together
	-- (data.together: the Horde's three first skull tests).
	local together = att.data.together or {}
	local doneLater, doneIn = 0, {}
	for i = #steps, 1, -1 do
		local step = steps[i]
		local group = together[step.key]
		local was = step.state == "done"
		if not was and doneLater - (group and doneIn[group] or 0) > 0 then step.state, step.raw = "done", "done" end
		if was then
			doneLater = doneLater + 1
			if group then doneIn[group] = (doneIn[group] or 0) + 1 end
		end
	end
	return steps
end

-- { steps, current, done, total, attuned, inBags }. Attuned: the last quest done, or the key in your bags.
function Att.Info(att)
	local steps = Att.Steps(att)
	local count = C_Item and C_Item.GetItemCount and ns.Plain(ns.Call(C_Item.GetItemCount, att.data.item), "number") or nil
	local has = count ~= nil and count > 0
	local attuned = steps[#steps].state == "done" or has
	local done = 0
	for _, step in ipairs(steps) do
		if attuned then step.state, step.raw = "done", "done" end -- (the key in hand: every step is behind you)
		if step.state == "done" then done = done + 1 end
	end
	return { steps = steps, current = ns.DungeonFinderChains.Current(steps), done = done, total = #steps,
		attuned = attuned, inBags = count == nil or has }
end

-- What the chain page draws while the guide is open (DungeonsFinderZoom.lua's Fill): the steps, the page's heading,
-- the chain's name for the tiles' tooltips, and the tip of a step.
function Att.Page(panel)
	local att = S.attune and Att.For("raid:" .. S.attune)
	if not att then return nil end
	local info = Att.Info(att)
	local data = att.data
	local page = {
		steps = info.steps, attuned = info.attuned,
		title = data.name .. " attunement",
		heading = info.attuned and ("This character is attuned for " .. data.name) or (data.name .. " attunement"),
	}
	-- The tip of a step; on the last one of an attuned character, where the key must be. warn: in orange.
	function page.Tip(step)
		if info.attuned and step.n == #info.steps then
			if not info.inBags then return ("The %s is not in your bags. You need it there to enter (the bank does not count)."):format(data.itemName), true end
			return ("Keep the %s in your bags: you need it there to enter. It need not be worn."):format(data.itemName), false
		end
		return data.tips and data.tips[step.key] or nil, false
	end
	return page
end

--------------------------------------------------------------------------------
-- The button on the banner
--------------------------------------------------------------------------------

local function Mark(atlas, width, height)
	return A.HasAtlas(atlas) and ("|A:%s:%d:%d|a "):format(atlas, height, width) or ""
end

function Att.ButtonText(info)
	if info.attuned then return Mark("worldquest-tracker-checkmark", 13, 12) .. "Attuned" end
	return Mark("LFG-lock", 10, 12) .. "Not attuned"
end

local function ButtonTip(self)
	local shown = self.shown
	if not shown then return end
	local data, info = shown.att.data, shown.info
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
	GameTooltip:SetText(data.name .. " attunement", 1, 0.82, 0)
	if info.attuned then
		GameTooltip:AddLine("This character is attuned.", 0.25, 1, 0.25, true)
		if not info.inBags then GameTooltip:AddLine(("The %s is not in your bags."):format(data.itemName), 1, 0.5, 0.25, true) end
	else
		GameTooltip:AddLine(("To enter you need the %s in your bags."):format(data.itemName), 1, 1, 1, true)
		GameTooltip:AddLine(("Step %d of %d: %s"):format(info.current.n, info.total, G.Title(info.current.key)), 0.62, 0.62, 0.62, true)
	end
	GameTooltip:AddLine(S.attune and "Click to see the bosses" or "Click to see the steps", 0.25, 1, 0.25)
	GameTooltip:Show()
end

local function Button(panel)
	local button = panel.attuneButton
	if button then return button end
	button = A.RedButton(panel.header, "", BUTTON_W)
	button:SetPoint("RIGHT", panel.header, "RIGHT", -BUTTON_RIGHT, 0)
	button:SetFrameLevel(panel.header:GetFrameLevel() + 6)
	button:SetScript("OnClick", Guard(function(self)
		Att.Toggle(panel)
		if GameTooltip.IsOwned and GameTooltip:IsOwned(self) then ButtonTip(self) end
	end))
	button:SetScript("OnEnter", Guard(ButtonTip))
	button:SetScript("OnLeave", A.HideTip)
	panel.attuneButton = button
	return button
end

--------------------------------------------------------------------------------
-- Open, close, draw
--------------------------------------------------------------------------------

local function Redraw(panel)
	if K.Render and panel.finder then K.Render(panel.finder) end
end

function Att.Close(panel)
	if not S.attune then return end
	S.attune, S.zoom, S.zoomStep = nil, nil, nil
	Redraw(panel)
end

function Att.Toggle(panel)
	if S.attune then Att.Close(panel) return end
	local att = Att.For(S.special)
	if not att or S.mode ~= "quests" then return end
	S.attune, S.zoomStep = att.key, nil
	S.zoom = att.chain[#att.chain]
	Redraw(panel)
end

-- No special page, another raid, or another mode than Dungeon quests: the guide's state goes, and with it the chain
-- page's (S.zoom is the guide's last quest while it is open - left standing it would open that quest's chain page on a
-- dungeon). DungeonsFinder.lua's Render: first thing, and again where a dungeon's own page is drawn.
function Att.Settle()
	if S.attune and (S.mode ~= "quests" or S.special ~= "raid:" .. S.attune) then
		S.attune, S.zoom, S.zoomStep = nil, nil, nil
	end
end

-- With every special page (DungeonsFinder.lua's Render): the button, and the guide in the raid page's place while it
-- is open. panel.attuneShown: the guide was drawn (the raid's own page is then not).
function Att.Draw(panel, special)
	panel.attuneShown = false
	local att = S.mode == "quests" and Att.For(special) or nil
	if not att then
		Att.Hide(panel)
		return
	end
	local info = Att.Info(att)
	local button = Button(panel)
	button.shown = { att = att, info = info }
	button:SetText(Att.ButtonText(info))
	button:Show()
	local Zoom = ns.DungeonFinderZoom
	if S.attune ~= att.key or not (Zoom and panel.detail) then return end
	S.zoom = att.chain[#att.chain]
	Zoom.Redraw(panel, nil)
	if panel.guide then
		panel.guide:Show()
		Zoom.GuideText(panel)
	end
	panel.attuneShown = true
end

-- Not a raid page with an attunement: the button away.
function Att.Hide(panel)
	if panel and panel.attuneButton then panel.attuneButton:Hide() end
	if panel then panel.attuneShown = false end
end

-- What is drawn, for the harness.
function Att.Facts(panel)
	local button = panel and panel.attuneButton
	return {
		button = button and button:IsShown() and button:GetText() or nil,
		open = S.attune, shown = panel and panel.attuneShown or false,
		title = panel and panel.detail and panel.detail:IsShown() and panel.detail.title:GetText() or nil,
	}
end

return Att
