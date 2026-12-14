-- SpookieUI > What's new (docs/mockups/wave7.html "5. What's new", wave7-news.png, wave7-chat.png): the patch notes
-- of Data/PatchNotes.lua as a page, one section per version - newest open, older ones folded with their count. A row:
-- chip 44 x 14 (New info, Fixed ok, Changed attention, on a 0.13 tint) at 12, the name at 66, the text muted at 200
-- (cut with "..." before the place; the whole text in the tooltip) and the place right-aligned in the note column; the
-- place lights under the pointer and a click runs the options search's jump (page, scroll, the row marked: one gesture).
-- After an update (General > Updates > After an update): one chat line 5 s after login, once per version per account
-- (Chat line), or the window opens on this page once, out of combat (Open page), or nothing (Off). "New" on the menu
-- row until the page is seen. A fresh install: nothing (nothing is new to someone who just installed it), and the
-- page shows only the current version. A version with no notes is never shown. Built lazily on first open.
-- New for you (UI/NewForYou.lua): its card is started from this module's OnEnable (late in the module order, the
-- others have started), and the title row's New for you button opens the last card again, over the window.
-- Motion: unfold a version = height 280 ms ease-out, rows' alpha after 60 ms (200 ms), the chevron turns 90 degrees in
-- 200 ms; folding goes back the same way. The chat line never animates. Reduce motion = end state.

local _, ns = ...

local Style, Motion = ns.Style, ns.Motion
local Guard = ns.Guard("what's new")

local MODULE_ID = "whatsnew"
local ROW, ROW2, HEAD = 30, 44, 32 -- ROW2: a note whose text takes two lines
local CHIP_W, CHIP_H = 44, 14
local COL_NAME, COL_TEXT = 66, 200
local FOOTER = 26
local SEP = " \226\128\186 " -- " > " as Blizzard's breadcrumbs draw it (U+203A)

local WhatsNew = {}
ns.WhatsNew = WhatsNew

local KINDS = {
	new = { label = "New", color = "info" },
	fix = { label = "Fixed", color = "ok" },
	changed = { label = "Changed", color = "attention" },
}
WhatsNew.KINDS = KINDS

--------------------------------------------------------------------------------
-- Data
--------------------------------------------------------------------------------

local function Compare(a, b) return ns.Profiles and ns.Profiles.CompareVersions(a, b) or 0 end

local function News()
	if type(SpookieUIDB) ~= "table" then return {} end
	if type(SpookieUIDB.news) ~= "table" then SpookieUIDB.news = {} end
	return SpookieUIDB.news
end

-- The versions the page shows: notes present, not newer than this build, not older than a fresh install.
function WhatsNew.Versions()
	local out = {}
	local since = News().since
	for _, entry in ipairs(ns.PatchNotes or {}) do
		if type(entry) == "table" and type(entry.notes) == "table" and #entry.notes > 0
			and Compare(entry.version, ns.VERSION) <= 0 and (since == nil or Compare(entry.version, since) >= 0) then
			out[#out + 1] = entry
		end
	end
	return out
end

function WhatsNew.Entry(version)
	for _, entry in ipairs(ns.PatchNotes or {}) do
		if entry.version == version then return entry end
	end
end

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
-- "2026-10-07" -> "7 Oct".
function WhatsNew.DateText(text)
	local _, month, day = tostring(text or ""):match("^(%d+)%-(%d+)%-(%d+)$")
	month, day = tonumber(month), tonumber(day)
	if not (month and day and MONTHS[month]) then return tostring(text or "") end
	return ("%d %s"):format(day, MONTHS[month])
end

-- Whether an option is the one a where's part names: its key, its label, or one of its formerKeys (a row that replaced
-- a retired one: Experience bars' Pet colour for the Pet bar check takes an older note's link too).
local function Names(option, part)
	if option.key == part or option.label == part then return true end
	for _, key in ipairs(option.formerKeys or {}) do
		if key == part then return true end
	end
	return false
end

-- The target a part names among these sections: an option (a `with` part too) first, then a section by its title.
-- A composed section (Menu.Compose) answers with its schema's own section (source); a made one (Ammo, a regrouped one)
-- has none, so its first row stands for it.
local function TargetIn(sections, part, composed)
	for _, section in ipairs(sections) do
		for _, option in ipairs(section.options or {}) do
			if Names(option, part) then return { option = option } end
			for _, extra in ipairs(option.with or {}) do
				if Names(extra, part) then return { option = extra } end
			end
		end
	end
	for _, section in ipairs(sections) do
		if section.title == part then
			if not composed then return { section = section } end
			if section.source then return { section = section.source } end
			local first = section.options and section.options[1]
			return first and { option = first } or nil
		end
	end
	return nil
end

-- A module's schema sections, through all of its tabs.
local function SchemaSections(def)
	local spec, out = def.page, {}
	for _, tab in ipairs(spec.tabs or { { sections = spec.sections or {} } }) do
		for _, section in ipairs(tab.sections or {}) do out[#out + 1] = section end
	end
	return out
end

-- The composed section of a tab that shows a target ({ option } or { section }, the schema's own tables), or nil.
local function SectionShowing(tab, target)
	if type(target) ~= "table" then return nil end
	for _, section in ipairs(tab and tab.sections or {}) do
		if target.section and section.source == target.section then return section end
		for _, option in ipairs(target.option and section.options or {}) do
			if option == target.option then return section end
			for _, extra in ipairs(option.with or {}) do
				if extra == target.option then return section end
			end
		end
	end
	return nil
end

-- "Category › Page › Tab › Section" of a page key, its tab and target, leaving out a part equal to the one before it
-- (controller Ruling 8: "Map › Rares › Rare mobs"): a guide reads "Guides & tools › Guide", SpookieUI's pages
-- "SpookieUI › Page", the overview "Overview". A tab is named only where the page shows a tab row.
local function Place(key, tab, target)
	local Tree = ns.Menu
	local page = Tree.Page(key)
	local tabs = Tree.Compose(key) or {}
	local spec = tab and tabs[tab]
	local parts = {}
	local function Add(text)
		if text and text ~= "" and text ~= parts[#parts] then parts[#parts + 1] = text end
	end
	Add(Tree.GroupTitle(key))
	Add(page.title)
	if spec and (#tabs > 1 or page.forceTabs) then Add(spec.title) end
	local section = SectionShowing(spec, target)
	Add(section and section.title)
	return table.concat(parts, SEP)
end

-- A note's where to the jump: { pageId = page key, tab = its host tab (nil: the page as it is), target, place } or nil
-- when it names no page, option or section (menu v3, plan 2026-10-19 Task 17). where = "<id>" or "<id>.<part>", the
-- part an option key, an option label or a section title:
--   id a module id: the part is looked up in that module's schema first, then located on the page and tab that show
--     it now (Menu.Locate: "navigation.Rare mobs" is Map > Rares; a module's own "enabled" is its switch); a bare
--     module id opens its home ("castTimer": Enemy plates > Cast bar);
--   id a page key of Data/Menu.lua (or the module did not have the part): the part is looked up in the page's composed
--     sections of every tab ("vendors.ammoTidy");
--   id an old page id (ALIASES: "trade"): its page.
-- Notes written before menu v3 name module ids; every where of Data/PatchNotes.lua resolves (docs/harness/menulinks.lua).
function WhatsNew.Resolve(where)
	if type(where) ~= "string" then return nil end
	local Tree = ns.Menu
	local id, rest = where:match("^([^%.]+)%.?(.*)$")
	if not id then return nil end
	local def = ns.modules[id]
	local key, tab, target
	if rest == "" then
		key, tab, target = Tree.Resolve(id)
	else
		local found = def and def.page and TargetIn(SchemaSections(def), rest)
		-- a page key, or an old page id's page (ALIASES)
		local pageKey = Tree.Page(id) and id or (not def and Tree.Resolve(id)) or nil
		if found then
			key, tab, target = Tree.Locate(id, nil, found)
		elseif rest == "enabled" and def and def.defaults and def.defaults.enabled ~= nil then
			-- a module's On switch that its schema draws as no row (the FPS counter's): its switch row or tab switch
			key, tab, target = Tree.Locate(id, nil, "switch")
		elseif pageKey then
			for index, composed in ipairs(Tree.Compose(pageKey) or {}) do
				found = TargetIn(composed.sections, rest, true)
				if found then
					key, tab, target = pageKey, index, found
					break
				end
			end
		end
	end
	if not (key and Tree.Page(key)) then return nil end
	if rest ~= "" and not target then return nil end
	return { pageId = key, tab = tab, target = target, place = Place(key, tab, target) }
end

-- The options search's jump to a note's place (UI/Search.lua Choose): the page fades in scrolled, the row is marked.
function WhatsNew.Jump(where)
	local place = WhatsNew.Resolve(where)
	if not place then return false end
	ns.Panel.ShowPage(place.pageId, { how = "jump", tab = place.tab, target = place.target, top = place.target == nil })
	return true
end

--------------------------------------------------------------------------------
-- The page
--------------------------------------------------------------------------------

local page = {}
WhatsNew.page = page

local function Width() return ns.Panel.CONTENT end

local function Chip(parent, kind)
	local chip = CreateFrame("Frame", nil, parent)
	chip:SetSize(CHIP_W, CHIP_H)
	local info = KINDS[kind] or KINDS.new
	local r, g, b = Style.Color(info.color)
	chip.fill = chip:CreateTexture(nil, "ARTWORK")
	chip.fill:SetAllPoints()
	chip.fill:SetColorTexture(r, g, b, 0.13)
	chip.text = Style.Text(chip, 11, info.color)
	chip.text:SetPoint("CENTER", 0, 0)
	chip.text:SetText(info.label)
	return chip
end

local function NoteRow(parent, note, index, width, y)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(width, ROW)
	row:SetPoint("TOPLEFT", 0, -y)
	if index > 1 then
		local hair = Style.Solid(row, "BORDER", "hair")
		hair:SetPoint("TOPLEFT", 12, 0)
		hair:SetPoint("TOPRIGHT", 0, 0)
		hair:SetHeight(1)
	end
	row.note = note
	row.chip = Chip(row, note.kind)
	row.chip:SetPoint("LEFT", 12, 0)
	row.name = Style.Text(row, 12, "text")
	row.name:SetPoint("LEFT", COL_NAME, 0)
	row.name:SetWidth(COL_TEXT - COL_NAME - 8)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.name:SetText(tostring(note.name or ""))
	local place = WhatsNew.Resolve(note.where)
	row.place = place
	row.link = CreateFrame("Button", nil, row)
	row.link.text = Style.Text(row.link, 11, "muted")
	row.link.text:SetPoint("RIGHT", 0, 0)
	row.link.text:SetText(place and place.place or "")
	row.link:SetSize(math.ceil(row.link.text:GetStringWidth() or 0) + 4, ROW)
	row.link:SetPoint("RIGHT", -4, 0)
	row.link:SetShown(place ~= nil)
	row.link:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	row.link:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	row.link:SetScript("OnClick", Guard(function() WhatsNew.Jump(note.where) end))
	-- The text up to the place (12 apart), wrapped to a second line when it is longer (2026-10-07 self-test: four notes
	-- needed 371 of 357 and were cut); the row grows to ROW2 then. Longer still, it is cut, whole in the tooltip.
	row.text = Style.Text(row, 12, "muted")
	row.text:SetPoint("LEFT", COL_TEXT, 0)
	local textW = width - COL_TEXT - 12 - (place and (row.link:GetWidth() + 4) or 0)
	row.text:SetWidth(textW)
	row.text:SetJustifyH("LEFT")
	row.text:SetWordWrap(true)
	if row.text.SetMaxLines then row.text:SetMaxLines(2) end
	row.text.cutWithTip = true
	row.text:SetText(tostring(note.text or ""))
	local ok, full = pcall(row.text.GetUnboundedStringWidth, row.text)
	row.height = (ok and type(full) == "number" and full > textW) and ROW2 or ROW
	row:SetHeight(row.height)
	-- The whole text under the pointer (the row cuts it before the place).
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(tostring(note.name or ""), 1, 1, 1)
		GameTooltip:AddLine(tostring(note.text or ""), 0.86, 0.87, 0.88, true)
		if place then GameTooltip:AddLine("Click the place to go there: " .. place.place, 0.52, 0.54, 0.57, true) end
		GameTooltip:Show()
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return row
end

-- One version: its head (title, date, "N changes" + chevron) and its rows, folded or open.
local function Section(parent, entry, newest)
	local W = Width()
	local section = CreateFrame("Frame", nil, parent)
	section:SetWidth(W)
	section.entry = entry
	local head = CreateFrame("Button", nil, section)
	head:SetPoint("TOPLEFT")
	head:SetSize(W, HEAD)
	section.head = head
	head.title = Style.Text(head, 14, "heading")
	head.title:SetPoint("LEFT", 0, 0)
	head.title:SetText(entry.version)
	head.date = Style.Text(head, 11, "muted")
	head.date:SetPoint("LEFT", head.title, "RIGHT", 8, 0)
	head.date:SetText(WhatsNew.DateText(entry.date) .. (entry.version == ns.VERSION and "  \194\183  this version" or ""))
	head.chevron = head:CreateTexture(nil, "ARTWORK")
	head.chevron:SetSize(12, 12)
	head.chevron:SetPoint("RIGHT", 0, 0)
	head.chevron:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
	head.chevron:SetVertexColor(Style.Color("muted"))
	head.count = Style.Text(head, 11, "muted")
	head.count:SetPoint("RIGHT", head.chevron, "LEFT", -6, 0)
	head.count:SetText(("%d change%s"):format(#entry.notes, #entry.notes == 1 and "" or "s"))
	head.rule = Style.Solid(head, "BORDER", "heading", 0.22)
	head.rule:SetPoint("LEFT", head.date, "RIGHT", 10, 0)
	head.rule:SetPoint("RIGHT", head.count, "LEFT", -10, 0)
	head.rule:SetHeight(1)
	head:SetScript("OnEnter", function(self) self.count:SetTextColor(Style.Color("text")) self.chevron:SetVertexColor(Style.Color("text")) end)
	head:SetScript("OnLeave", function(self) self.count:SetTextColor(Style.Color("muted")) self.chevron:SetVertexColor(Style.Color("muted")) end)
	head:SetScript("OnClick", Guard(function() WhatsNew.Toggle(entry.version) end))
	-- The rows, clipped while the section unfolds.
	local body = CreateFrame("Frame", nil, section)
	body:SetPoint("TOPLEFT", 0, -HEAD)
	body:SetWidth(W)
	body:SetClipsChildren(true)
	section.body = body
	body.content = CreateFrame("Frame", nil, body)
	body.content:SetPoint("TOPLEFT")
	section.rows = {}
	local y = 0
	for index, note in ipairs(entry.notes) do
		section.rows[index] = NoteRow(body.content, note, index, W, y)
		y = y + section.rows[index].height
	end
	body.content:SetSize(W, y)
	section.full = y
	section.open = newest
	local shown = newest and section.full or 0
	body:SetHeight(math.max(0.001, shown))
	body.content:SetAlpha(newest and 1 or 0)
	body:SetShown(newest)
	head.chevron:SetRotation(newest and -math.pi / 2 or 0)
	section.shown = shown
	section:SetHeight(HEAD + shown)
	return section
end

local function Layout()
	local y = 0
	for _, section in ipairs(page.sections or {}) do
		section:ClearAllPoints()
		section:SetPoint("TOPLEFT", 0, -y)
		y = y + HEAD + (section.shown or 0) + 12
	end
	if page.child then page.child:SetHeight(math.max(1, y + 12)) end
end

-- Fold or unfold a version (the head's click): the height tweens, the rows fade in after 60 ms, the chevron turns.
function WhatsNew.Toggle(version, instant)
	for _, section in ipairs(page.sections or {}) do
		if section.entry.version == version then
			local open = not section.open
			section.open = open
			local body, head = section.body, section.head
			local from, to = section.shown or 0, open and section.full or 0
			local rotFrom, rotTo = open and 0 or -math.pi / 2, open and -math.pi / 2 or 0
			body:Show()
			local function Step(p)
				section.shown = from + (to - from) * p
				body:SetHeight(math.max(0.001, section.shown))
				section:SetHeight(HEAD + section.shown)
				Layout()
			end
			if instant then
				Step(1)
				head.chevron:SetRotation(rotTo)
				body.content:SetAlpha(open and 1 or 0)
				body:SetShown(open)
				return true
			end
			Motion.Run(section, "fold", 0.28, 0, Step, function() if not section.open then body:Hide() end end, Motion.EaseOut)
			Motion.Run(head.chevron, "turn", 0.2, 0, function(p) head.chevron:SetRotation(rotFrom + (rotTo - rotFrom) * p) end, nil, Motion.EaseOut)
			if open then
				body.content:SetAlpha(0)
				Motion.Run(body.content, "fade", 0.2, 0.06, function(p) body.content:SetAlpha(p) end, nil, Motion.EaseOut)
			else
				Motion.Run(body.content, "fade", 0.14, 0, function(p) body.content:SetAlpha(1 - p) end)
			end
			return true
		end
	end
	return false
end

-- The sections for the versions shown now; built again only when that list changed (a fresh install's first login).
function WhatsNew.Render()
	if not page.child then return end
	local versions = WhatsNew.Versions()
	local key = {}
	for index, entry in ipairs(versions) do key[index] = entry.version end
	key = table.concat(key, ",")
	if page.sections and page.builtFor == key then return end
	for _, section in ipairs(page.sections or {}) do section:Hide() end
	page.sections = {}
	for index, entry in ipairs(versions) do page.sections[index] = Section(page.child, entry, index == 1) end
	page.builtFor = key
	page.empty:SetShown(#page.sections == 0)
	Layout()
end

local function Build(frame)
	page.frame = frame
	local W = Width()
	local title = Style.Text(frame, 18, "text")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText("What's new")
	local version = Style.Text(frame, 11, "muted")
	version:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 10, 2)
	version:SetText("SpookieUI " .. ns.VERSION)
	-- New for you (UI/NewForYou.lua): the card the last update showed at login, again, over this window. Shown while
	-- there is one.
	page.forYou = ns.Widgets.Button(frame, "New for you", Guard(function()
		if ns.NewForYou then ns.NewForYou.Reopen(ns.Panel.Window and ns.Panel.Window()) end
	end))
	page.forYou:SetHeight(22)
	page.forYou:SetPoint("TOPRIGHT", 0, 0)
	page.forYou:SetShown(ns.NewForYou ~= nil and ns.NewForYou.Latest() ~= nil)
	local scroll = CreateFrame("ScrollFrame", nil, frame)
	scroll:SetPoint("TOPLEFT", 0, -34)
	scroll:SetPoint("BOTTOMRIGHT", 0, FOOTER + 4)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(math.max(0, math.min(range, (self:GetVerticalScroll() or 0) - delta * ROW * 2)))
	end)
	page.scroll = scroll
	page.child = CreateFrame("Frame", nil, scroll)
	page.child:SetSize(W, 1)
	scroll:SetScrollChild(page.child)
	page.empty = Style.Text(page.child, 12, "muted")
	page.empty:SetPoint("TOPLEFT", 0, -8)
	page.empty:SetText("No notes for this version.")
	WhatsNew.Render()
	local footer = CreateFrame("Frame", nil, frame)
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(FOOTER)
	local line = Style.Solid(footer, "BORDER", "line")
	line:SetPoint("TOPLEFT")
	line:SetPoint("TOPRIGHT")
	line:SetHeight(1)
	local text = Style.Text(footer, 11, "muted")
	text:SetPoint("LEFT", 0, -1)
	text:SetPoint("RIGHT", 0, -1)
	text:SetJustifyH("LEFT")
	text:SetWordWrap(false)
	text:SetText("Click where a change is to go there  \194\183  /spookie new opens this page")
end

--------------------------------------------------------------------------------
-- After an update
--------------------------------------------------------------------------------

local function NotesNow()
	local entry = WhatsNew.Entry(ns.VERSION)
	return entry and type(entry.notes) == "table" and #entry.notes or 0
end

-- "New" on the menu row while this version's notes are unseen.
local function PaintTag()
	if not (ns.Panel and ns.Panel.SetNavTag) then return end
	local news = News()
	local unseen = news.seen ~= ns.VERSION and NotesNow() > 0
	ns.Panel.SetNavTag(MODULE_ID, unseen and "New" or nil, "info")
end

function WhatsNew.MarkSeen()
	News().seen = ns.VERSION
	PaintTag()
end

function WhatsNew.Open()
	-- A window that became protected cannot be shown in combat (UI/Panel.lua Toggle): say so instead.
	local window = ns.Panel.Window and ns.Panel.Window()
	if InCombatLockdown() and window and window:IsProtected() then
		ns.Print("What's new opens after combat: /spookie new.")
		return false
	end
	ns.Panel.ShowPage(MODULE_ID)
	return true
end

-- The chat line (wave7-chat.png).
function WhatsNew.ChatLine()
	local count = NotesNow()
	return ("updated to %s - %d change%s. Type /spookie new to see them."):format(ns.VERSION, count, count == 1 and "" or "s")
end

-- PLAYER_LOGIN (the module's OnEnable): a fresh install takes the current version as seen; an update says itself
-- once per version per account, the way General > Updates says.
function WhatsNew.OnLogin()
	-- New for you's card (UI/NewForYou.lua): here, once the modules before this one have started.
	if ns.NewForYou then
		local ok, err = pcall(ns.NewForYou.OnLogin)
		if not ok then ns.HandleError(err) end
	end
	local news = News()
	if news.announced == nil and news.seen == nil and ns.freshInstall then
		news.since, news.seen, news.announced = ns.VERSION, ns.VERSION, ns.VERSION
	end
	PaintTag()
	if news.announced == ns.VERSION then return end
	if NotesNow() == 0 then news.announced = ns.VERSION return end
	local launchers = ns.GetDB("launchers")
	local mode = launchers and launchers.afterUpdate or "off"
	if mode ~= "chat" and mode ~= "page" then news.announced = ns.VERSION return end
	local tries = 0
	local function Say()
		if news.announced == ns.VERSION then return end
		if mode == "chat" then
			news.announced = ns.VERSION
			ns.Print(WhatsNew.ChatLine())
		elseif InCombatLockdown() then
			-- The page opens once, out of combat: looked at again later, no event kept for it.
			tries = tries + 1
			if tries < 30 then C_Timer.After(10, Guard(Say)) end
		else
			news.announced = ns.VERSION
			WhatsNew.Open()
		end
	end
	C_Timer.After(5, Guard(Say))
end

ns.RegisterModule(MODULE_ID, {
	group = "SpookieUI",
	title = "What's new",
	passive = true, -- no neutral needed (the setup's Off): a page of the options window
	defaults = {},
	OnEnable = function() WhatsNew.OnLogin() end,
})

ns.modules[MODULE_ID].page = {
	sections = {},
	noReset = true,
	search = "patch notes changes changelog news update updates version",
	footer = "Click where a change is to go there  \194\183  /spookie new opens this page",
	overlay = {
		ShouldShow = function() return true end,
		Build = function(frame) Build(frame) end,
		OnShow = Guard(function()
			WhatsNew.Render()
			WhatsNew.MarkSeen()
			if page.forYou then page.forYou:SetShown(ns.NewForYou ~= nil and ns.NewForYou.Latest() ~= nil) end
		end),
		OnHide = function() GameTooltip:Hide() end,
	},
}
