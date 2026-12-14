-- The Tips view of the Dungeon quests panel (replaces Path, the user 2026-11-24): what you want to know when you are
-- stuck, so you don't have to search the web. Top: "In short", 3 or 4 lines, each with a Blizzard icon that says
-- what kind of tip it is (where, key, danger, boss, quest, good to know). A divider names the source. Below: the most
-- useful Wowhead comments as rows, the vote count left of each (an up arrow over the number) and the year under it.
-- Data: Data/DungeonTips.lua. Every text wraps at its full width and every row is as tall as its text (measured with
-- GetStringHeight after the width is set, measured again a frame later when a font came in late): nothing is cut.
-- With a quest open (its chain page) the view is about that quest instead (the user 2026-11-24: you get stuck on a
-- quest, not on a dungeon): its name on top, its goal line, then its Wowhead comments (Data/QuestTips.lua, generated).
-- The quest stays open under Tips: Quests comes back to the same page and step (DungeonsFinder.lua SetView).
-- The list scrolls (the panel's Scroll: Blizzard's minimal bar, dark fades at the edge that has more).

local _, ns = ...

local K = ns.DungeonFinderKit
local A, L, S = K.A, K.L, K.S
local Font = A.Font

local Tips = {}
ns.DungeonFinderTips = Tips

-- In the right inset's units: the area under the banner (the Quests view's strip + list area).
local T = {
	X = 4, Y = 80, W = 702, H = 440,
	PAD = 12, -- left and right inside the list
	HEAD_Y = 12, HEAD_GAP = 10, -- "In short" and the space under it
	ICON = 18, ICON_X = 14, TEXT_X = 42, GIST_GAP = 9,
	DIV_GAP = 18, DIV_H = 14, -- the divider and the space around it
	ROW_GAP = 6, ROW_PAD = 9, VOTE_W = 44, ROW_TEXT_X = 54, YEAR_GAP = 4,
	BOTTOM = 14,
}
Tips.T = T

-- The kinds of tip: the game's own icons (Interface\Icons squares cropped like the spellbook's).
local ICONS = {
	map = { file = "Interface\\Icons\\INV_Misc_Map_01", crop = true },
	key = { file = "Interface\\Icons\\INV_Misc_Key_03", crop = true },
	warn = { file = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew" },
	boss = { file = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull" },
	quest = { file = A.QUEST_AVAILABLE or "Interface\\GossipFrame\\AvailableQuestIcon" },
	note = { file = "Interface\\Icons\\INV_Misc_Note_01", crop = true },
}

local function SetIcon(texture, kind)
	local icon = ICONS[kind] or ICONS.note
	texture:SetTexture(icon.file)
	if icon.crop then texture:SetTexCoord(0.08, 0.92, 0.08, 0.92) else texture:SetTexCoord(0, 1, 0, 1) end
end

-- A wrapping text: whole lines, as many as it needs.
local function Wrapping(parent, object, size, width)
	local fs = Font(parent, "ARTWORK", object, size)
	fs:SetWordWrap(true)
	if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
	if fs.SetMaxLines then fs:SetMaxLines(0) end
	fs:SetJustifyV("TOP")
	fs:SetWidth(width)
	return fs
end

local function Height(fs)
	return math.ceil(fs:GetStringHeight() or 0)
end

--------------------------------------------------------------------------------
-- Building
--------------------------------------------------------------------------------

local function NewGist(child)
	local row = CreateFrame("Frame", nil, child)
	row:SetWidth(T.W)
	row.icon = row:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(T.ICON, T.ICON)
	row.icon:SetPoint("TOPLEFT", T.ICON_X, 0)
	row.text = Wrapping(row, "GameFontHighlight", 13, T.W - T.TEXT_X - T.PAD)
	row.text:SetPoint("TOPLEFT", T.TEXT_X, -2)
	if row.text.SetSpacing then row.text:SetSpacing(2) end
	return row
end

local function NewSaid(child)
	local row = CreateFrame("Frame", nil, child)
	row:SetWidth(T.W - T.PAD)
	-- A quiet card: a faint warm shade, no border (no stretched button art).
	row.bg = A.Solid(row, "BACKGROUND", 1, 0.9, 0.7, 0.045)
	row.bg:SetAllPoints()
	row.edge = A.Solid(row, "BORDER", 1, 0.82, 0, 0.35)
	row.edge:SetPoint("TOPLEFT", 0, 0)
	row.edge:SetPoint("BOTTOMLEFT", 0, 0)
	row.edge:SetWidth(2)
	-- The votes: the up arrow over the number it counts.
	row.arrow = row:CreateTexture(nil, "ARTWORK")
	row.arrow:SetTexture("Interface\\Buttons\\Arrow-Up-Up")
	row.arrow:SetSize(14, 14)
	row.arrow:SetPoint("TOP", row, "TOPLEFT", T.VOTE_W / 2 + 2, -T.ROW_PAD + 1)
	row.votes = Font(row, "ARTWORK", "GameFontNormal", 13)
	row.votes:SetWidth(T.VOTE_W)
	row.votes:SetJustifyH("CENTER")
	row.votes:SetPoint("TOP", row, "TOPLEFT", T.VOTE_W / 2 + 2, -T.ROW_PAD - 14)
	row.text = Wrapping(row, "GameFontHighlight", 12, T.W - T.PAD - T.ROW_TEXT_X - T.PAD)
	A.Color(row.text, A.HI)
	if row.text.SetSpacing then row.text:SetSpacing(2) end
	row.text:SetPoint("TOPLEFT", T.ROW_TEXT_X, -T.ROW_PAD)
	row.year = Font(row, "ARTWORK", "GameFontDisableSmall", 11)
	row.year:SetWidth(T.W - T.PAD - T.ROW_TEXT_X - T.PAD)
	return row
end

function Tips.Build(panel)
	local view = CreateFrame("Frame", nil, panel.body)
	view:SetAllPoints(panel.body)
	view:SetSize(L.RIGHT_W, L.RIGHT_H)
	view:Hide()
	panel.tipsView = view
	panel.tipsScroll, panel.tipsChild = K.Scroll(view, T.X, T.Y, T.W, T.H, 14, 24)
	local child = panel.tipsChild
	child.gists, child.said = {}, {}
	-- "In short"
	child.head = CreateFrame("Frame", nil, child)
	child.head:SetSize(T.W, 20)
	-- "In short" for a dungeon; the quest's own name when a quest is open (it wraps: long names stay whole).
	child.head.text = Wrapping(child.head, "GameFontNormal", 15, T.W - 2 * T.PAD)
	child.head.text:SetPoint("TOPLEFT", T.PAD, 0)
	child.head.text:SetText("In short")
	-- The divider: a rule on each side of its label.
	local div = CreateFrame("Frame", nil, child)
	div:SetSize(T.W, T.DIV_H)
	div.label = Font(div, "ARTWORK", "GameFontNormalSmall", 11)
	div.label:SetPoint("CENTER", div, "CENTER", 0, 0)
	div.label:SetText("What players say on Wowhead")
	div.left = A.Rule(div, "ARTWORK", 7)
	div.right = A.Rule(div, "ARTWORK", 7)
	child.div = div
	-- No tips for this dungeon (yet).
	child.none = Wrapping(child, "GameFontDisable", 13, T.W - 2 * T.PAD)
	child.none:SetPoint("TOPLEFT", T.PAD, -T.HEAD_Y)
	child.none:SetText("No tips for this dungeon yet.")
	child.none:Hide()
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

-- Places everything top to bottom from the texts' measured heights; returns the frames in order (for the rise).
local function Layout(panel)
	local child = panel.tipsChild
	local order = {}
	local y = T.HEAD_Y
	local function Put(frame, x, h)
		frame.x, frame.y = x, y
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", x, -y)
		frame:SetHeight(h)
		order[#order + 1] = frame
		y = y + h
	end
	if child.head:IsShown() then
		Put(child.head, 0, math.max(20, Height(child.head.text)))
		y = y + T.HEAD_GAP
	end
	for _, row in ipairs(child.gists) do
		if row:IsShown() then
			local h = math.max(T.ICON, Height(row.text) + 2)
			Put(row, 0, h)
			y = y + T.GIST_GAP
		end
	end
	if child.none:IsShown() then
		-- Nothing from players: said once, in grey, where the rows would start.
		y = y + 4
		child.none:ClearAllPoints()
		child.none:SetPoint("TOPLEFT", T.PAD, -y)
		y = y + Height(child.none) + T.GIST_GAP
	end
	if child.div:IsShown() then
		y = y + T.DIV_GAP - T.GIST_GAP
		local labelW = A.TextWidth(child.div.label)
		local side = math.floor((T.W - labelW) / 2) - T.PAD - 10
		child.div.left:ClearAllPoints()
		child.div.left:SetPoint("LEFT", child.div, "LEFT", T.PAD, 0)
		child.div.left:SetWidth(math.max(side, 10))
		child.div.right:ClearAllPoints()
		child.div.right:SetPoint("RIGHT", child.div, "RIGHT", -T.PAD, 0)
		child.div.right:SetWidth(math.max(side, 10))
		Put(child.div, 0, T.DIV_H)
		y = y + T.DIV_GAP - 4
	end
	for _, row in ipairs(child.said) do
		if row:IsShown() then
			local textH = Height(row.text)
			row.year:ClearAllPoints()
			row.year:SetPoint("TOPLEFT", T.ROW_TEXT_X, -(T.ROW_PAD + textH + T.YEAR_GAP))
			local yearH = row.year:GetText() and (Height(row.year) + T.YEAR_GAP) or 0
			local h = math.max(T.ROW_PAD + textH + yearH + T.ROW_PAD, 2 * T.ROW_PAD + 30)
			Put(row, T.PAD / 2, h)
			y = y + T.ROW_GAP
		end
	end
	panel.tipsScroll:SetContentHeight(y + T.BOTTOM)
	return order
end

-- The open quest's step (the chain page's chosen step, else the step you are on), or nil on the list.
local function OpenQuest(panel)
	if not S.zoom then return nil end
	local page = panel.detail
	local G = K.G
	local key = S.zoomStep or (page and page.chosen and page.chosen.key) or S.zoom
	local id = G.QuestID and G.QuestID(key)
	local quest = ns.Data.Quests and ns.Data.Quests[key] or {}
	return { key = key, id = id, title = G.Title and G.Title(key) or quest.title, goal = quest.goal }
end

function Tips.Draw(panel, dungeon)
	local child = panel.tipsChild
	if not child then return end
	local key = dungeon and dungeon.key
	local gist, said, head, none
	local open = OpenQuest(panel)
	if open then
		-- A quest: its name, what it asks (its goal line), then what players say about it.
		key = "quest:" .. tostring(open.key)
		head = open.title or "This quest"
		gist = open.goal and { { icon = "quest", text = open.goal } } or {}
		said = open.id and ns.Data.QuestTips and ns.Data.QuestTips[open.id] or {}
		none = "No player tips for this quest yet."
	else
		local data = key and ns.Data.DungeonTips and ns.Data.DungeonTips[key]
		gist = data and data.gist or {}
		said = data and data.said or {}
		head = "In short"
		none = "No tips for this dungeon yet."
	end
	local again = panel.tipsKey == key
	panel.tipsKey = key
	child.head.text:SetText(head)
	child.head:SetShown(open ~= nil or #gist > 0)
	child.none:SetText(none)
	child.none:SetShown(#said == 0)
	for i, tip in ipairs(gist) do
		local row = child.gists[i] or NewGist(child)
		child.gists[i] = row
		SetIcon(row.icon, tip.icon)
		row.text:SetText(tip.text)
		row:Show()
	end
	for i = #gist + 1, #child.gists do child.gists[i]:Hide() end
	child.div:SetShown(#said > 0)
	for i, c in ipairs(said) do
		local row = child.said[i] or NewSaid(child)
		child.said[i] = row
		row.votes:SetText(tostring(c.votes or 0))
		row.text:SetText(c.text)
		row.year:SetText(c.year and tostring(c.year) or nil)
		row:Show()
	end
	for i = #said + 1, #child.said do child.said[i]:Hide() end
	if not again then panel.tipsScroll:SetVerticalScroll(0) end
	panel.tipsOrder = Layout(panel)
	-- A font that came in late measures short on the first pass: measured again on the next frame.
	C_Timer.After(0, function()
		if panel.tipsKey == key and panel.tipsView and panel.tipsView:IsShown() then Layout(panel) end
	end)
end

-- The tips come in (a dungeon chosen, the tab clicked): the rows rise, 30 ms apart.
function Tips.In(panel, delay)
	K.ContentIn(panel.tipsOrder or {}, delay)
end
