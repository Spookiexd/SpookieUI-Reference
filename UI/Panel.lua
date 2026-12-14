-- The options window. It renders any module's page from data; it knows nothing about what the options do.
--
-- page = {
--   preview  = { Build = function(frame) end, OnShow = function() end, OnHide = function() end },  (optional)
--              height = 100  a taller strip than the standard 84
--              scenes = { faction = { Build = function(frame) end, Update = function(frame) end,
--                                     OnShow = function() end, OnHide = function() end }, ... }
--                  pictures the strip can switch to: what the row under the pointer changes. Each is built into a
--                  frame of its own the first time it shows; Update redraws it from the current values (on show and
--                  after every change, in place); OnShow / OnHide start and stop what it runs. Build, OnShow and
--                  OnHide above are then the scene called "default".
--              default = "faction"   the scene the page opens on and comes back to (else "default")
--              Scene = function(name) end   told each time another scene starts to show (optional)
--   A section or an option says which scene it belongs to with  preview = "faction"  (an option's own beats its
--   section's; rows with neither belong to the default). Resting on a row shows its scene, changing its value shows
--   it at once; leaving the rows goes back to the default after a pause. (An option's preview that is a function is
--   the sound speaker below, not a scene.)
--   sections = {
--     { title = "Format", options = {
--         { key = "decimals", label = "Decimals", type = "choice", choices = { { value = 0, label = "0" }, ... } },
--         { key = "suffix", label = 'Add "s"', type = "check" },
--         { key = "size", label = "Size", type = "slider", min = 6, max = 24, step = 1 },
--         { key = "font", label = "Font", type = "select", choices = listOrFunction, width = 150 },
--         { key = "color", label = "Colour", type = "color" },
--         { label = "Add spell", type = "spell", suggest = function(text) end, set = function(value) end },  a search box
--         -- a hand row { heading = "Layout" }: a small sub-heading inside a section (11 muted), no control
--         -- section.prepare = function(section) end: run before each build (rows that come from the settings)
--         -- any option: dependsOn = "otherKey"  or  enabledIf = function(db) return bool end
--         --             a dependsOn key that is not a check names its off value: dependsOff = "none" (or a list,
--         --             { "off", 0 }); without it any value but false or nil counts as on (Panel.DependsMet)
--         --             hint = "why this is greyed out"  (shown in muted text while the row is disabled)
--         --             tip = "what this does, in one or two lines"  (a tooltip on the row; pages carry no prose)
--         --             preview = function() end  (a speaker icon next to the widget that plays the chosen sound)
--         -- an option without a key reads and writes through  get = function() end, set = function(value) end
--         --             keys = { "a", "b" }: the settings of this page's module it stands for (its changed dot, the
--         --             section's count and Reset, its right-click resets them all); defaultText = "..." for its dot
--         -- module = "qol": the key lives in that module's settings (its changed dot, the section's count and
--         --             Reset use that module's defaults); with reset = function() end that reset runs instead
--         -- a slider: unit = "%" / " yd"  (the changed dot's "Default: 30%")
--         -- decorate = function(region, widget, note) end  (a full row: the module's own pieces after the control)
--         -- a button with reset = function() end: its own Reset button beside it (a place's Move | Reset; 0.99.115),
--         --             the row's right-click runs it too; resetText = "..." for another word
--         -- notes = { "Moved", "Blizzard's place" } (or a function giving the list): every text a note function can
--         --             say, so the note column keeps room for the longest
--         -- rowShownIf = function(db) return bool end  (on a row's first option: the whole row is on the page only
--         --             while true; the rows and sections below move up - Experience bars' portrait rows)
--   a section: meta = "Hunters, warlocks" (or a function): a muted note in its head, before "N changed · Reset";
--              metaColor = "muted" (default "faint": who the section is for). A row hint equal to it is not repeated.
--         { label = "Copy the chat", type = "button", text = "Open", onClick = function() end },
--     } },
--   },
--   tabs        = { { title = "Spell name", sections = { ... } }, ... },  instead of sections: one tab per subject,
--                 shown as a tab row under the preview; only the chosen tab's sections are on screen
--   titleButton = { label = "Choose a style...", onClick = function() end },                        (optional)
--   titleButtons = { { label = "Move" or function() return "..." end, onClick = function() end,
--                      get = function() return active end, enabledIf = function(db) end, tip = "..." } },
--                 buttons in the title row; one whose get returns true is drawn active (optional)
--                 moveMode = true on a Move / Lock button: Shift-click opens the one move mode (UI/MoveMode.lua)
--                 with the page's element chosen
--   search      = "extra words"  on a page, section or option: words a player may type that its name lacks;
--   searchHidden = true          on an option: left out of the options search (UI/Search.lua)
--   notice      = function(db) return nil or { title = "...", detail = "..." } end,  below the sections (optional);
--                 action = { label, onClick, primary = true } puts one button at its end (primary: Widgets.PrimaryButton)
--   noReset     = true,                                                           no reset button (optional)
--   offDetail   = "...",   the Off band's text while the page's switch is off, when part of the page runs on another
--                 page's switch (optional; default "nothing here runs; your settings are kept")
--   overlay     = { ShouldShow = function(db) end, Build = function(frame) end, OnShow = function() end,
--                   OnHide = function() end },   a full-page stand-in for the page, e.g. a first-visit chooser
-- }
-- A module may also give  test = { Start = function() end, Stop = function(stillWanted) end, Shown = function() return
-- boolean end }  (or several: tests = { [name] = test }): its stand-ins - sample casts on nameplates, a looping swing,
-- an arrow target. Which tests a page's tab runs, and the words for them, are Menu.TestOf's (Data/Menu.lua TEST).
-- Test mode (spec 4c; plan 2026-10-19 Task 7) is one state for the whole window: a button right before Reset on every
-- tab with stand-ins; while on, the open tab's tests run, an info band under the Off band says what they show, and the
-- preview carries a "Test mode" mark. They stop with Stop(state) on a tab or page change, the window hiding and the state
-- going off, and with Stop(false) in combat (Panel listens to the fight only while the state is on and the window shows):
-- nothing of a test runs in combat, and the open tab's tests start again after it. A preview may have scenes.test (the
-- strip stays on it while the tests run: no hover switching) or testOnly = true (drawn only while they run; it unfolds
-- as a band does; testOnly = "moduleId:name": only while that one runs - a strip several tabs share); a test may hold
-- another scene of the open strip with Panel.HoldScene (Enemy plates' shared strip, one scene per tab:
-- Modules/Nameplates/EnemyPreview.lua).
-- A module whose defaults have an "enabled" key is switched by the title row's switch of the tab that shows it
-- (Menu.Compose leaves its "enabled" option out of that tab's sections), or by a switch row in another tab's section.
--
-- Panel.OpenOverlay(id) / Panel.CloseOverlay(id, fromFrame) switch between a page and its overlay; with fromFrame
-- the page's preview strip grows out of that frame's place.
--
-- Menu v3 (docs/specs/2026-10-18-menu-v3-design.md 4b, 4e; plan 2026-10-19 Task 5): the window shows HOST pages, not
-- modules. A host page is one page of Menu.lua's tree (a page key: "enemyPlates", "bags", "general"), its tabs
-- composed from the modules' schemas above (Menu.Compose: each section keeps its own module, section.module). A tab
-- takes its switch, title buttons, footer, preview, overlay and requires / notice bands from its source module
-- (tab.src); every row reads and writes the settings of its section's module (an option.module still wins for the
-- value). Ids from outside - a page key, an old page id, a module id, "module.Section" - open the page and tab that hold
-- them (Menu.Resolve). The title row: the page's switch at the left (a page with several tabs: every tab at once; one
-- tab: that tab; a guide: the guide), the tab's buttons and its Reset at the right. The tab row: the open tab's own
-- small switch at its right end. A module's preview strip and overlay are made once and shown by whichever page and
-- tab show that module.
--
-- A guide's own page (Dungeons > Group Finder, Class quests, Hunter pets; plan 2026-10-19 Task 6) is a custom tab
-- (tab.custom = the module whose page.overlay draws it, tab.customHeight = its height or "fill"): the module's overlay
-- is not a cover any more but an area at the top of the tab's scroll child, its sections under it. Its frame is made
-- once per module (page.customFrames[tab] on every page that shows it); Build(frame, { embedded = true, titleAnchor =
-- the page's title }) runs the first time the tab shows, OnShow / OnHide as the tab shows and hides; the module's "?"
-- (frame.help) sits after the page's title while the tab shows. A page's data button (Menu page `button`: Library
-- Books' "Open Library Books") is a default button in the title row (page.dataButton). A guide that is off: its Off band
-- ("<Guide> is off"), the body at 0.45, its title buttons dead but Reset.

local _, ns = ...

local Style, Widgets, Motion = ns.Style, ns.Widgets, ns.Motion
-- Menu v3's tree and switches (Menu.lua, MenuSwitches.lua). Never a local named Menu: a bare "Menu." reads as
-- Blizzard's menu system (docs/harness/lint.lua; controller Ruling 19).
local Tree = ns.Menu
local Panel = {}
ns.Panel = Panel

local WIDTH, HEIGHT = 860, 660
local HEADER, NAV = 42, 150
local PAD, ROW, PREVIEW = 16, 30, 84
local FOOTER = 26 -- the hint line at the foot of every page (docs/DESIGN.md v2)
local DEFAULT_FOOTER = "Right-click a row to reset it  ·  Mouse over a row for details"
local CONTENT = WIDTH - NAV - PAD * 2
Panel.CONTENT, Panel.PREVIEW, Panel.FOOTER = CONTENT, PREVIEW, FOOTER

-- A section's meta (a string, or a function that gives one) as text, or nil.
local function MetaText(meta)
	if type(meta) == "function" then meta = meta() end
	if type(meta) == "number" then return tostring(meta) end
	return type(meta) == "string" and meta or nil
end

local function ForClassText(classOnly)
	return "For " .. (ns.CLASS_PLURAL[classOnly] or classOnly) .. " only"
end

local window
local pages = {}      -- page key -> built host page
local previews = {}   -- module id -> its preview strip, made once (every page and tab showing the module shows it)
local pagePreviews = {} -- a page's shared preview's name (Menu page `preview`) -> its strip, made once
local overlays = {}   -- module id -> its overlay's frame, made once
local customs = {}    -- module id -> its custom area { frame, built, broken }, made once (a guide's page, Task 6)
local current
-- Test mode (see the header): the window's one state; whether a fight pauses it (PLAYER_REGEN_DISABLED .. ENABLED, heard
-- only while the state is on and the window shows); the tests started now, in start order; true while Panel itself
-- stops a test (a test that reports its own end then, TestMode.lua's samples, does not turn the state off).
local testEnabled, testFight = false, false
local runningTests = {}
local stoppingTests = false
local BAND_GAP = 6 -- under each band over the sections

-- The source module of a page's tab (the open one when index is nil): its switch, buttons, preview and overlay.
local function TabSrc(page, index)
	local tab = page and page.tabs and page.tabs[index or page.tab or 1]
	return tab and tab.src
end

-- The open tab's Test mode entry ({ tests, text }; Menu.TestOf), or nil.
local function TestEntry(page)
	if not page or page.static then return nil end
	return Tree.TestOf(page.id, page.tab or 1)
end

-- Whether the page's stand-ins run now: the state on, no fight, the window showing this page's body (no overlay over
-- it), and its open tab has stand-ins. The lockdown counts too: the window may be asked to show a page in a fight before
-- Panel hears the fight's events.
local function TestActive(page)
	if not (testEnabled and window and window:IsShown() and page and page == current and not page.overlayShown) then return false end
	if testFight or InCombatLockdown() then return false end
	return TestEntry(page) ~= nil
end

-- Whether a testOnly strip is drawn now: while the open tab's stand-ins run; a strip whose testOnly names one test
-- ("moduleId:name", as Data/Menu.lua TEST does) only while that test is among them. Plan 2026-10-19 Task 12: Vendors'
-- Vendor and Ammo tabs share the merchant's strip, and For me's tab shows the Character panel module's.
local function StripActive(page, spec)
	if not TestActive(page) then return false end
	if type(spec.testOnly) ~= "string" then return true end
	local want = Tree.TestRef(spec.testOnly)
	for _, test in ipairs(TestEntry(page).tests) do
		if test == want then return true end
	end
	return false
end

--------------------------------------------------------------------------------
-- Page
--------------------------------------------------------------------------------

local CONSTRUCTORS = {
	check = function(parent, option, onChange, onReset) return Widgets.Checkbox(parent, { onChange = onChange, onReset = onReset }) end,
	choice = function(parent, option, onChange, onReset) return Widgets.Segmented(parent, { choices = option.choices, onChange = onChange, onReset = onReset }) end,
	select = function(parent, option, onChange, onReset) return Widgets.Dropdown(parent, { choices = option.choices, width = option.width, onChange = onChange, onReset = onReset }) end,
	slider = function(parent, option, onChange, onReset) return Widgets.Slider(parent, { min = option.min, max = option.max, step = option.step, onChange = onChange, onReset = onReset }) end,
	color = function(parent, option, onChange, onReset) return Widgets.ColorSwatch(parent, { onChange = onChange, onReset = onReset }) end,
	-- a spell search box (a spell list's "Add spell"): option.suggest(text) -> matches, option.set(value) adds one
	spell = function(parent, option, onChange) return Widgets.SpellInput(parent, { width = option.width, placeholder = option.placeholder,
		suggest = option.suggest, onSubmit = function(value) onChange(value) end }) end,
	button = function(parent, option)
		local button = Widgets.Button(parent, option.text, option.onClick)
		function button:SetValue() end
		function button:SetEnabled(enabled)
			self:SetAlpha(enabled and 1 or 0.35)
			self:EnableMouse(enabled)
		end
		return button
	end,
}

local Same = ns.Same

-- Whether an option's dependsOn key is on in db. A select, choice or slider key is on unless it holds its dependsOff
-- value (one value or a list): "none" and 0 are true in Lua, so without dependsOff such a row never greyed (options
-- audit 2026-10-18: Focus cast's colours on "interrupt", Threat's "At" on "sound"). The search's greyed results
-- (UI/Search.lua) ask the same.
function Panel.DependsMet(option, db)
	local key = option.dependsOn
	if not key then return true end
	local value = db[key]
	if not value then return false end
	local off = option.dependsOff
	if type(off) == "table" then
		for _, offValue in ipairs(off) do if value == offValue then return false end end
		return true
	end
	return off == nil or value ~= off
end

local UpdateScene -- defined with the preview scenes below
local Relayout -- defined with the sections below

local function EaseIn(t) return t * t * t end

-- The title of a category of the tree ("Combat").
local function CategoryTitle(catKey)
	for _, c in ipairs(Tree.Categories()) do
		if c.key == catKey then return c.title end
	end
	return tostring(catKey)
end

-- What is off on the open tab of a category page (spec 4, 4e): "category" (every page of its category is off),
-- "page" (a page with several tabs: every tab off), "tab" (the open tab's switch), or nil; on a guide "guide" (its
-- switch off; a guide with nothing to switch never reads off). SpookieUI's pages and the overview: nil.
local function OffState(page)
	local info, tab = page.menu, page.tabs[page.tab or 1]
	if not (info and tab) then return nil end
	if info.kind == "guide" then
		if not Tree.GuideOn(page.id) and Tree.Blocked("guide", page.id) ~= "none" then return "guide" end
		return nil
	end
	if info.kind ~= "category" then return nil end
	if not Tree.CategoryOn(info.cat) then return "category" end
	if #page.tabs > 1 and not Tree.PageOn(page.id) then return "page" end
	if tab.switch and not Tree.TabOn(page.id, page.tab) then return "tab" end
	return nil
end

-- Whether a write of a module's "enabled" from a tab of the page (a switch row, a Reset) waits for the end of combat:
-- the tab's Menu.Blocked says "combat" (a module under it touches action buttons or secure frames, AFTER_COMBAT) - as
-- the title and tab switches are refused then.
local function SwitchWaits(page, tabIndex)
	return Tree.Blocked("tab", page.id, tabIndex or page.tab or 1) == "combat"
end

-- The page switch's state, and why it cannot be used now (Menu.Blocked: "combat", "class", "none"), by what it
-- stands for: every tab of the page, its one tab, or the guide.
local function PageSwitchState(page)
	local kind, key = page.switchKind, page.id
	if kind == "page" then return Tree.PageOn(key), Tree.Blocked("page", key) end
	if kind == "tab" then return Tree.TabOn(key, 1), Tree.Blocked("tab", key, 1) end
	if kind == "guide" then return Tree.GuideOn(key), Tree.Blocked("guide", key) end
	return nil
end

-- A frame's alpha to `to`: at once, or (a switch flipped under the open page) over 220 ms, going down after `delay`.
-- A frame already there or on its way there is left alone (a second repaint in the same flip does not cut the fade).
local function Fade(frame, to, animate, delay)
	if not frame or frame.dimTo == to then return end
	frame.dimTo = to
	Motion.Stop(frame, "dim")
	local from = frame:GetAlpha()
	if not animate or math.abs(from - to) < 0.001 then
		frame:SetAlpha(to)
		return
	end
	Motion.Run(frame, "dim", 0.22, to < from and (delay or 0) or 0, function(p) frame:SetAlpha(from + (to - from) * p) end,
		function() frame:SetAlpha(to) end)
end

-- One band of a kind ("requires", "notice"; n-th: one per module of the open tab), made as it is first needed.
local function BandOf(page, kind, n)
	local list = page.bandList[kind]
	if not list[n] then
		local band = Widgets.Band(page.bandArea, CONTENT)
		band:Hide()
		list[n] = band
	end
	return list[n]
end

-- The Off band comes and goes: it unfolds from the title (its place 0 -> 34 with a fade, 240 ms ease-out; the rows
-- glide down with it) and folds back (180 ms ease-in) when a switch flips under the open page; at once when the page
-- or the tab just opened (spec 5).
local function FoldBand(page, band, shown, animate)
	local full = band:GetHeight() + BAND_GAP
	if shown == (band.wanted or false) then
		if shown then
			if not band.folding then band.slot = full end
			band:Show()
		end
		return
	end
	band.wanted = shown
	if not animate then
		Motion.Stop(band, "fold")
		band.folding = nil
		band.slot = shown and full or nil
		band:SetAlpha(1)
		band:SetShown(shown)
		return
	end
	local fromSlot = band:IsShown() and (band.slot or full) or 0
	local fromAlpha = band:IsShown() and band:GetAlpha() or 0
	local toSlot, toAlpha = shown and full or 0, shown and 1 or 0
	band.folding = true
	band:Show()
	Motion.Run(band, "fold", shown and 0.24 or 0.18, 0, function(p)
		band.slot = fromSlot + (toSlot - fromSlot) * p
		band:SetAlpha(fromAlpha + (toAlpha - fromAlpha) * p)
		page.LayoutBands()
	end, function()
		band.folding = nil
		if not shown then
			band:Hide()
			band.slot = nil
		end
		band:SetAlpha(1)
		page.LayoutBands()
	end, shown and Motion.EaseOut or EaseIn)
end

-- A row greys (or wakes) over 200 ms after `delay`: its label's colour and its control's alpha.
local function GreyRow(bound, fromKey, toKey, fromAlpha, toAlpha, delay)
	local fr, fg, fb = Style.Color(fromKey)
	local tr, tg, tb = Style.Color(toKey)
	local label, widget = bound.label, bound.widget
	Motion.Run(label, "grey", 0.2, delay, function(p)
		label:SetTextColor(fr + (tr - fr) * p, fg + (tg - fg) * p, fb + (tb - fb) * p)
		bound.greyAlpha = fromAlpha + (toAlpha - fromAlpha) * p
		widget:SetAlpha(bound.greyAlpha)
	end, function() bound.greyAlpha = nil end)
end

-- menuToo: false when the caller refreshes the side menu itself right after (Panel.RefreshAll), so no RefreshSoon timer
-- is armed only to be dropped.
local function RefreshPage(page, menuToo)
	if page.static then return end
	local index = page.tab or 1
	local tab = page.tabs[index]
	-- A switch flipped under the open page moves (the Off band unfolds, rows grey one after another, the body and
	-- preview dim); a page or tab that just opened shows its state at once (spec 5: nothing replays).
	local animate = (not page.calm and page.frame:IsVisible()) and true or false
	page.calm = false
	local dbs, defaultsOf = {}, {}
	local function DB(id)
		if not id then return {} end
		local db = dbs[id]
		if db == nil then
			db = ns.GetDB(id) or false
			dbs[id] = db
		end
		return db or {}
	end
	local function Defaults(id)
		local defaults = defaultsOf[id]
		if not defaults then
			local def = ns.modules[id]
			defaults = def and def.defaults and ns.ResetDefaults(def) or {}
			defaultsOf[id] = defaults
		end
		return defaults
	end

	-- The switches: the page's at the title's left, the open tab's at the tab row's end; an off tab's name faint.
	local off = OffState(page)
	local offChanged = animate and page.lastOff ~= nil and page.lastOff ~= (off or false)
	page.lastOff = off or false
	if page.pageSwitch then
		local on, why = PageSwitchState(page)
		page.pageSwitch:SetValue(on, animate)
		page.pageSwitch:SetEnabled(why == nil, why)
		page.titleText:SetTextColor(Style.Color(on and "text" or "muted"))
	end
	if page.tabSwitch then
		local has = tab.switch ~= nil
		page.tabSwitch:SetShown(has)
		page.tabSwitchName:SetShown(has)
		if has then
			local on = Tree.TabOn(page.id, index)
			local why = Tree.Blocked("tab", page.id, index)
			page.tabSwitch:SetValue(on, animate)
			page.tabSwitch:SetEnabled(why == nil, why)
			page.tabSwitchName:SetText(tab.title or "")
			page.tabSwitchName:SetTextColor(Style.Color(on and "muted" or "faint"))
		end
	end
	for i, button in ipairs(page.tabRowButtons or {}) do
		local t = page.tabs[i]
		local tabOff = page.menu.kind == "category" and t.switch ~= nil and not Tree.TabOn(page.id, i)
		if i == index then
			button.colorKey = tabOff and "muted" or "text"
		else
			button.colorKey = tabOff and "faint" or "muted"
		end
		button.text:SetTextColor(Style.Color(button.colorKey))
		button.marker:SetShown(i == index)
	end
	-- The open tab's Reset waits whole in combat when the tab's switches do (ResetTab): faint, its tooltip says why; the
	-- pointer stays on it for that tooltip.
	local reset = page.resetButtons and page.resetButtons[index]
	if reset then
		reset.waits = SwitchWaits(page, index)
		reset:SetAlpha(reset.waits and 0.35 or 1)
	end

	-- The bands over the sections, in order: Off; requires and notice for every module of the open tab.
	local offBand = page.bands.off
	-- The category's Turn on in combat, when the category waits for the end of it (Action bars: action buttons, secure
	-- frames, macros): refused like the switches, so it says "after combat" and is faint; a refused click repaints
	-- (final review 2026-10-19).
	local turnOnWaits = off == "category" and Tree.Blocked("category", page.menu.cat) == "combat"
	offBand.button:SetAlpha(turnOnWaits and 0.35 or 1)
	if off == "category" then
		local cat = page.menu.cat
		offBand:Set(CategoryTitle(cat) .. " is off", turnOnWaits and "nothing on this page runs; Turn on after combat"
			or "nothing on this page runs; your settings are kept", "info", "Turn on", function()
			if not Tree.SetCategory(cat, true) then RefreshPage(page) end
		end)
	elseif off == "page" then
		offBand:Set(page.menu.title .. " is off", "nothing here runs; your settings are kept", "muted")
	elseif off == "tab" then
		local spec = ns.modules[tab.src] and ns.modules[tab.src].page
		offBand:Set("Off", spec and spec.offDetail or "nothing here runs; your settings are kept", "muted")
	elseif off == "guide" then
		offBand:Set(page.menu.title .. " is off", "none of it runs or loads; your settings are kept", "muted")
	end
	FoldBand(page, offBand, off ~= nil, offChanged)
	local used, requiresShown, attention = { requires = 0, notice = 0 }, false, false
	for _, id in ipairs(tab.modules) do
		local def = ns.modules[id]
		local spec = def and def.page
		if spec then
			local requires = spec.requires
			local needed = requires and not off and ns.GetDB(requires.id) and not ns.GetDB(requires.id).enabled
			if needed then
				used.requires = used.requires + 1
				local band = BandOf(page, "requires", used.requires)
				band:Set(requires.label, requires.detail, "attention", "Turn on", function()
					ns.ByPlayer(ns.SetOption, requires.id, "enabled", true)
					Panel.RefreshAll()
				end)
				band:Show()
				requiresShown = true
			end
			local info = spec.notice and spec.notice(DB(id)) or nil
			if info then
				used.notice = used.notice + 1
				local band = BandOf(page, "notice", used.notice)
				band:Set(info.title, info.detail, info.color or "attention", info.action and info.action.label, info.action and function()
					info.action.onClick()
					RefreshPage(page)
				end, info.action and info.action.primary)
				band:Show()
				attention = true
			end
		end
	end
	for _, kind in ipairs({ "requires", "notice" }) do
		local list = page.bandList[kind]
		for n = used[kind] + 1, #list do list[n]:Hide() end
	end
	page.requiresShown = requiresShown
	page.attention = attention or requiresShown
	page.LayoutBands()

	-- Off dims (spec 4b, 4e): a tab with a switch of its own dims its whole body; a page or its category off dims the
	-- body; anything off dims the preview. A module switch's rows grey through their dependsOn, below.
	local bodyDim = off == "page" or off == "category" or off == "guide"
	local tabDim = off == "tab" and tab.switch ~= nil and tab.switch.own == true
	Fade(page.scrollFrame, bodyDim and 0.45 or 1, offChanged, 0.06)
	for i, child in ipairs(page.children) do Fade(child, (i == index and tabDim) and 0.45 or 1, offChanged and i == index, 0.06) end
	-- (A page's shared preview stays whole for one tab off: the other tabs' parts are on it; model-enemyplates-tab-off.)
	if page.pv then Fade(page.pv.frame, (off and not (off == "tab" and page.pagePreview)) and 0.45 or 1, offChanged) end
	-- A guide off: its title buttons are dead (0.35, no click) but Reset (spec 4b); the Paint buttons read it below.
	page.buttonsDead = off == "guide"
	for _, button in ipairs(page.plainButtons or {}) do
		button:SetAlpha(page.buttonsDead and 0.35 or 1)
		button:EnableMouse(not page.buttonsDead)
	end

	-- Every row: its value, and whether it is live, from its section's module's settings (an option.module keeps its
	-- value in that module's). A switch going off greys the open tab's rows top to bottom, 30 ms apart (8 steps at
	-- most), 200 ms each; coming on they wake together.
	local stagger = offChanged and {} or nil
	local playerClass = select(2, UnitClass("player"))
	for _, bound in ipairs(page.bound) do
		local option = bound.option
		local db = DB(bound.module)
		if option.get then bound.widget:SetValue(option.get())
		elseif option.module then bound.widget:SetValue(DB(option.module)[option.key])
		else bound.widget:SetValue(db[option.key]) end
		local enabled = true
		if option.dependsOn then enabled = Panel.DependsMet(option, db) end
		if option.enabledIf then enabled = enabled and option.enabledIf(db) end
		-- a section of another class's module tab (qol's Growl, on Hunter pets): dead for this character
		if bound.classOnly and playerClass ~= bound.classOnly then enabled = false end
		-- a switch row whose write waits for the end of combat (the extra pet bar): dead, and says so
		local waits = option.key == "enabled" and not option.get and SwitchWaits(page, bound.tab)
		if waits then enabled = false end
		enabled = enabled and true or false
		local alphaBefore = bound.widget:GetAlpha()
		bound.widget:SetEnabled(enabled)
		local alphaAfter = bound.widget:GetAlpha() -- the control's own alpha for this state: a grey's target
		if bound.greyAlpha then bound.widget:SetAlpha(bound.greyAlpha) end -- a row still greying keeps its place
		-- faint is for disabled text only; muted stays secondary text (docs/DESIGN.md, v2)
		local colorKey = enabled and (bound.inline and "muted" or "text") or "faint"
		if bound.colorKey ~= colorKey then
			if stagger and bound.colorKey and bound.tab == index then
				stagger[#stagger + 1] = { bound = bound, from = bound.colorKey, to = colorKey, alpha = alphaBefore, toAlpha = alphaAfter,
					enabled = enabled }
			else
				Motion.Stop(bound.label, "grey")
				bound.greyAlpha = nil
				bound.label:SetTextColor(Style.Color(colorKey))
			end
			bound.colorKey = colorKey
		end
		if bound.icon then
			bound.icon:SetDesaturated(not enabled)
			bound.icon:SetAlpha(enabled and 1 or 0.45)
		end
		-- The note column: a disabled row's reason when that reason is not the row right above (a child row's parent
		-- is in plain sight), else the option's own note.
		local noteText, noteColor = nil, "muted"
		if waits then noteText = "after combat" end
		-- (A hint the section's head says already - "Hunters, warlocks" - is not repeated on the row.)
		if not noteText and not enabled and option.hint and not bound.child and not page.requiresShown and option.hint ~= bound.headMeta then
			noteText, noteColor = option.hint, "attention"
		end
		if not noteText and option.note then
			if type(option.note) == "function" then noteText = option.note(db) else noteText = option.note end
			-- noteColor: a status token for the note ("faint" for "Game setting", "attention" for "needs X").
			local wanted = type(option.noteColor) == "function" and option.noteColor(db) or option.noteColor
			if type(wanted) == "string" then noteColor = wanted end
		end
		if bound.note then
			bound.note:SetText(noteText or "")
			bound.note:SetTextColor(Style.Color(noteColor))
		end
		-- shownIf: a control that is only there in one state (Interface's "Turn on" while the game's Auto Loot is off).
		if option.shownIf then bound.widget:SetShown(option.shownIf(db) and true or false) end
	end
	if stagger and #stagger > 0 then
		table.sort(stagger, function(a, b) return (a.bound.y or 0) < (b.bound.y or 0) end)
		local rank, lastY = -1, nil
		for _, entry in ipairs(stagger) do
			if entry.bound.y ~= lastY then rank, lastY = rank + 1, entry.bound.y end
			GreyRow(entry.bound, entry.from, entry.to, entry.alpha, entry.toAlpha, entry.enabled and 0 or math.min(rank, 7) * 0.03)
		end
	end

	-- A key of a row: differs from its module's default? (keys are { module id, key })
	local function Differs(ref)
		local id, key = ref[1], ref[2]
		if not (ns.modules[id] and ns.GetDB(id)) then return false end
		local default = Defaults(id)[key]
		return default ~= nil and not Same(DB(id)[key], default)
	end
	-- The changed dots (wave 1): one per row whose value differs from its default, in place; a reset fades it out.
	for _, entry in ipairs(page.dots or {}) do
		local changed = false
		for _, ref in ipairs(entry.keys) do
			if Differs(ref) then changed = true end
		end
		entry.dot:SetChanged(changed)
	end
	-- Each section says how many of its options differ from the defaults, with a Reset for that section alone; and its
	-- own meta text (section.meta: who it is for, or a fact of the whole section) before that.
	for _, section in ipairs(page.sectionMeta or {}) do
		local changed = 0
		for _, ref in ipairs(section.keys) do
			if Differs(ref) then changed = changed + 1 end
		end
		section.meta:SetShown(changed > 0)
		section.reset:SetShown(changed > 0)
		section.meta:SetText(changed .. " changed  \194\183")
		local headText = section.headText
		-- A meta given as a function is read again on every refresh ("4 of 30 character macros").
		local source = section.source
		if headText and type(source) == "table" and type(source.meta) == "function" then headText:SetText(MetaText(source.meta) or "") end
		if headText then
			headText:ClearAllPoints()
			if changed > 0 then
				headText:SetPoint("RIGHT", section.meta, "LEFT", -8, 0)
			else
				headText:SetPoint("RIGHT", section.holder, "TOPRIGHT", 0, -section.headHeight / 2)
			end
		end
		section.rule:ClearAllPoints()
		section.rule:SetPoint("LEFT", section.title, "RIGHT", 10, 0)
		if headText then
			section.rule:SetPoint("RIGHT", headText, "LEFT", -10, 0)
		elseif changed > 0 then
			section.rule:SetPoint("RIGHT", section.meta, "LEFT", -10, 0)
		else
			section.rule:SetPoint("RIGHT", section.holder, "TOPRIGHT", 0, -section.headHeight / 2)
		end
	end
	for _, button in ipairs(page.titleButtons or {}) do button:Paint() end
	-- The side menu (UI/SideMenu.lua): a row of this page may have turned a page, category or guide on or off (its
	-- node, its count, its place under the Off line) or raised a notice (the attention square). Once a frame however
	-- many values change in it (a slider drag).
	if menuToo ~= false then ns.SideMenu.RefreshSoon() end
	Relayout(page)
	UpdateScene(page.pv) -- in place: the scene on show is redrawn with the new values, nothing replays
	Panel.UpdateReloadBar()
end

-- Section layout v3 (docs/design-audit/2026-09-28-options-v3.md, approved 2026-09-28): the width is used. A section is
-- a calm-blue title with a rule, then rows 30 high with hairlines between them. Rows pack what fits:
--   checks     up to four per row across the page (two in a half section) - a family of switches reads as one line
--   pair       two small controls side by side, one per half (X / Y, Width / Height, Placed / Order)
--   full       a wide control (a choice of 4+, a set drawn with `with`) on its own row
-- Labels are measured: in each half of a section the controls start 12 after that half's longest label, so no row
-- has a gap wider than its own section's labels. Two short sections, or a section marked `side = true`, sit side by
-- side. A section may give its rows by hand: `rows = { { "keyA", "keyB" }, { "keyC" } }` (keys or labels).
-- A hand row may start with a row label (LK): `{ label = "Show", "Spell name", "Spell icon" }` - the label in the
-- section's label column, the checks after it on a slot grid every such row of the section shares.
-- Nothing overflows its region: a set's sliders and selects give up width, a segmented choice its padding; a pair
-- that still cannot fit becomes two full rows, and a section that cannot fit half the page is not put beside another.
-- In a half section a family (Minions: Pets, Guardians, Totems) takes quarter slots when its labels fit them, else
-- flows on one line, and wraps under its first child when even that is too long.
local SECTION_GAP, SECTION_HEAD, GUTTER = 20, 32, 16
local HALF = (CONTENT - GUTTER) / 2
local SLIDER_MIN, SELECT_MIN = 106, 100 -- the least a slider (a 60 track + its value box) and a select shrink to

local measure -- a FontString used to measure labels before they are placed
local function LabelWidth(text, size)
	if not measure then measure = Style.Text(UIParent, 12, "text") measure:Hide() end
	Style.SetFont(measure, Style.UI_FONT, size or 12, "")
	measure:SetText(text or "")
	return math.ceil(measure:GetStringWidth())
end

local function IsCheck(option) return option.type == "check" and not option.with end

-- A check may carry an icon (option.icon: a file ID or path, or a function returning one - a spell list's spell): a
-- 16 px square between its box and its label, which then starts ICON_ROOM later.
local CHECK_ICON, ICON_ROOM = 16, 16 + 6
local function CheckLabelWidth(option)
	return LabelWidth(option.label) + ((option.type == "check" and option.icon) and ICON_ROOM or 0)
end

-- The icon's texture for a check that carries one (the question mark when its function answers nothing), or nil.
local function CheckIcon(region, option)
	if not (option.type == "check" and option.icon) then return nil end
	local file = option.icon
	if type(file) == "function" then
		local ok, value = pcall(file)
		file = ok and value or nil
	end
	if type(file) ~= "number" and type(file) ~= "string" then file = 134400 end
	local icon = region:CreateTexture(nil, "ARTWORK")
	icon:SetSize(CHECK_ICON, CHECK_ICON)
	icon:SetTexture(file)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) -- the spell icon's own border trimmed, as on the plates
	return icon
end

-- How wide an option's control will be, before it exists (UI/Widgets.lua sizes).
-- A button row's own Reset beside its button (option.reset on a button: a place's Move | Reset, 0.99.115): 8 after the
-- button, as wide as Widgets.Button makes it; 0 for any other row.
local RESET_GAP = 8
local function HasResetButton(option) return option.type == "button" and type(option.reset) == "function" end
local function ResetRoom(option)
	if not HasResetButton(option) then return 0 end
	return RESET_GAP + LabelWidth(option.resetText or "Reset") + 24
end

local function ControlWidth(option)
	if option.type == "check" then return 14 end
	if option.type == "slider" then return 142 end
	if option.type == "color" then return 24 end
	if option.type == "select" then return option.width or 140 end
	if option.type == "spell" then return option.width or 220 end
	if option.type == "button" then return LabelWidth(option.text) + 24 + ResetRoom(option) end
	if option.type == "choice" then
		local width = 0
		for _, choice in ipairs(type(option.choices) == "table" and option.choices or {}) do width = width + LabelWidth(choice.label) + 20 end
		return width
	end
	return 140
end

-- The room a row's note column needs after its control (16 and its widest text at 11), 0 when it never shows one:
-- the option's note (a string, or what its function says now) and, unless the row is a child (whose parent row is
-- the reason), its hint. (2026-10-12, the options text fit: a slider given a half section's spare width left
-- Game font's "Game setting" no room at all, and two paired buttons cut Launchers' "Settings, layout, keys, bars,
-- macros".)
local function NoteRoom(option, child)
	local widest = 0
	local function Take(text)
		if type(text) == "string" and text ~= "" then widest = math.max(widest, LabelWidth(text, 11)) end
	end
	local note = option.note
	if type(note) == "function" then
		local ok, text = pcall(note, {})
		note = ok and text or nil
	end
	Take(note)
	-- Every text a note function can say (option.notes: a list, or a function giving one). 0.99.115: a note read once
	-- here said what it said at build ("Default place"), not its longest ("With SpookieUI's toasts").
	local notes = option.notes
	if type(notes) == "function" then
		local ok, list = pcall(notes)
		notes = ok and list or nil
	end
	if type(notes) == "table" then for _, text in ipairs(notes) do Take(text) end end
	if not child then Take(option.hint) end
	return widest > 0 and (16 + widest) or 0
end

-- Wide: a set, a choice of four or more, or a control that with its label and note does not fit half the page.
local function IsWide(option)
	if option.with then return true end
	if option.type == "choice" and type(option.choices) == "table" and #option.choices >= 4 then return true end
	return 12 + LabelWidth(option.label) + 12 + ControlWidth(option) + NoteRoom(option) + 12 > HALF
end

-- A hand row's name for an option: the option table itself (menu v3's regrouped sections, where labels repeat), its
-- key, else its label. taken: the options earlier rows drew; one of them named again (by its label) is not drawn twice,
-- and is no missing option either (2026-10-18: the extra pet bar's row { "attach", "Position" } drew the "Position"
-- choice twice and its Reset button never).
local function OptionRef(section, ref, taken)
	if type(ref) == "table" then return ref, taken[ref] end
	for _, option in ipairs(section.options) do
		if option.key == ref then return option, taken[option] end
	end
	local again
	for _, option in ipairs(section.options) do
		if option.label == ref then
			if not taken[option] then return option end
			again = option
		end
	end
	return again, again ~= nil
end

-- The least width a control can be given (the fit pass in BuildSection shrinks to this).
local function SegmentWidth(option, pad)
	local width = 0
	for _, choice in ipairs(type(option.choices) == "table" and option.choices or {}) do width = width + math.max(24, LabelWidth(choice.label) + pad) end
	return width
end

local function MinControlWidth(option)
	if option.type == "slider" then return SLIDER_MIN end
	if option.type == "select" then return math.min(option.width or 140, SELECT_MIN) end
	if option.type == "choice" then return SegmentWidth(option, 8) end
	return ControlWidth(option)
end

-- The least width a row needs for this option with its control at controlX: the control, a speaker, a set's members,
-- its note.
local function MinRowWidth(option, controlX)
	local width = controlX + MinControlWidth(option)
	if type(option.preview) == "function" then width = width + 26 end
	for _, extra in ipairs(option.with or {}) do width = width + 14 + LabelWidth(extra.label, 11) + 6 + MinControlWidth(extra) end
	return width + NoteRoom(option) + 12
end

-- Checks in a flowing line: box at x, its label 8 after it, the next box 18 after the label (24 after a family's
-- parent). What does not fit continues on the next line, under the first child.
local FLOW_GAP, FLOW_FAMILY_GAP = 18, 24

local function FlowRows(items, width, family)
	local out, row, x, childX = {}, nil, 12, nil
	for index, option in ipairs(items) do
		local need = 14 + 8 + CheckLabelWidth(option)
		if row and #row.items > 0 and x + need + 6 > width then
			out[#out + 1] = row
			row = nil
			x = childX or 12
		end
		if not row then row = { items = {}, checks = true, flow = true, family = family and #out == 0, flowX = #out > 0 and x or nil } end
		row.items[#row.items + 1] = option
		x = x + need + ((index == 1 and family) and FLOW_FAMILY_GAP or FLOW_GAP)
		if index == 1 then childX = x end
	end
	if row then out[#out + 1] = row end
	return out
end

local function FlowWidth(items, family)
	local x = 12
	for index, option in ipairs(items) do x = x + 14 + 8 + CheckLabelWidth(option) + (index < #items and ((index == 1 and family) and FLOW_FAMILY_GAP or FLOW_GAP) or 6) end
	return x
end

-- A check needs its box (at 12), 8, its label and 6 after it; with a note, 8 more, the note (11) and 12 after it
-- (2026-10-12: "Rank gains" beside its note "Tab and tooltips" got one slot and was cut to "Ra...").
local function CheckNeed(option)
	local need = CheckLabelWidth(option) + 40
	local note = option.note
	if type(note) == "function" then
		local ok, text = pcall(note, {})
		note = ok and text or nil
	end
	if type(note) == "string" and note ~= "" then need = need + 8 + LabelWidth(note, 11) + 6 end
	return need
end

-- Pairs checked at the label columns their section really has (BuildSection puts a half's controls after that
-- half's longest label, a dependant's 20 more): a pair whose control and note cannot fit its half there becomes two
-- full rows; again until none is left (2026-10-12: Cast bar > Fill's "Cannot be interrupted" moved "Finished"'s
-- swatch so far right that its hint "Blizzard's own with Default" was cut).
local function SplitTightPairs(rows, section)
	local childOf, parentKey = {}, nil
	for _, option in ipairs(section.options) do
		local child = option.dependsOn ~= nil and option.dependsOn == parentKey
		childOf[option] = child
		if not child then parentKey = option.key end
	end
	for _ = 1, 4 do
		local column = { 0, 0 }
		for _, row in ipairs(rows) do
			if not row.checks and not row.lead then
				for index, option in ipairs(row.items) do
					local half = (row.pair and index == 2) and 2 or 1
					column[half] = math.max(column[half], LabelWidth(option.label) + (childOf[option] and 20 or 0))
				end
			end
		end
		local out, split = {}, false
		for _, row in ipairs(rows) do
			local tight = false
			if row.pair then
				for index, option in ipairs(row.items) do
					if MinRowWidth(option, 12 + column[(index == 2) and 2 or 1] + 12) > HALF then tight = true end
				end
			end
			if tight then
				out[#out + 1] = { items = { row.items[1] } }
				out[#out + 1] = { items = { row.items[2] } }
				split = true
			else
				out[#out + 1] = row
			end
		end
		rows = out
		if not split then break end
	end
	return rows
end

-- The rows of a section: hand-given, or packed. quiet: no chat line for a hand row that names no option (the
-- layout is measured more than once).
local function PackRows(section, width, quiet)
	local rows = {}
	if section.rows then
		local taken = {}
		for _, refs in ipairs(section.rows) do
			if refs.heading then
				-- a sub-heading inside a section ("Layout", "Look", "Time"): 11 muted text, no control
				rows[#rows + 1] = { items = {}, heading = refs.heading }
			end
			if refs.block then
				-- A block of checks under one row label (a class in a spell list): its parts (sub = "Slows" ...) one
				-- after another, section.perLine (4) to a line, wrapped lines aligned under the first column. The lines
				-- after the first carry no hairline and share the block's hover band and its label's right-click.
				local block = { label = refs.label, lines = 0, options = {} }
				local perLine = section.perLine or 4
				for _, part in ipairs(refs.block) do
					local items = {}
					for _, ref in ipairs(part) do
						local option, again = OptionRef(section, ref, taken)
						if again then -- drawn already
						elseif option then
							taken[option] = true
							items[#items + 1] = option
							block.options[#block.options + 1] = option
						elseif not quiet then
							ns.Print(("layout: section '%s' names no option '%s'"):format(tostring(section.title), tostring(ref)))
						end
					end
					for start = 1, #items, perLine do
						local line = { items = {}, checks = true, lead = block.lines == 0 and refs.label or "", block = block,
							cont = block.lines > 0, sub = start == 1 and part.sub or nil }
						for index = start, math.min(#items, start + perLine - 1) do line.items[#line.items + 1] = items[index] end
						rows[#rows + 1] = line
						block.lines = block.lines + 1
					end
				end
			end
			local row = { items = {}, lead = refs.label }
			local allChecks = true
			for _, ref in ipairs(refs) do
				local option, again = OptionRef(section, ref, taken)
				if again then -- drawn already
				elseif option then
					taken[option] = true
					row.items[#row.items + 1] = option
					if not IsCheck(option) then allChecks = false end
				elseif not quiet then
					ns.Print(("layout: section '%s' names no option '%s'"):format(tostring(section.title), tostring(ref)))
				end
			end
			row.checks = allChecks and #row.items > 0
			row.pair = not row.checks and #row.items == 2
			if not row.checks then row.lead = nil end
			-- A pair whose halves cannot hold their controls falls back to two full rows; so does a pair in a half
			-- section, which has no second half (2026-10-12: Unit frames' "Focus's opacity" sat in the section beside).
			local split = row.pair and width < CONTENT - 1
			if row.pair and not split then
				for _, option in ipairs(row.items) do
					if MinRowWidth(option, 12 + LabelWidth(option.label) + 12) > HALF then split = true end
				end
			end
			if split then
				rows[#rows + 1] = { items = { row.items[1] } }
				rows[#rows + 1] = { items = { row.items[2] } }
			elseif #row.items > 0 then
				rows[#rows + 1] = row
			end
		end
		-- An option no hand row names is still drawn, on a row of its own at the end, never silently left out.
		for _, option in ipairs(section.options) do
			if not taken[option] then rows[#rows + 1] = { items = { option } } end
		end
		return SplitTightPairs(rows, section)
	end
	local wideSection = width >= CONTENT - 1
	local options, i = section.options, 1
	local parents = {} -- keys other options depend on
	for _, option in ipairs(options) do if option.dependsOn then parents[option.dependsOn] = true end end
	local function Alone(option) return option.dependsOn == nil and not (option.key and parents[option.key]) end
	while i <= #options do
		local option = options[i]
		if IsCheck(option) then
			-- A run of checks, packed into slots: four per row across the page, two in a half section. A check that
			-- others depend on starts a row of its own with the checks that follow it (a family: Minions, Pets ...).
			local capacity = wideSection and 4 or 2
			local row, used = { items = {}, checks = true }, 0
			local function Flush()
				if #row.items > 0 then rows[#rows + 1] = row end
				row, used = { items = {}, checks = true }, 0
			end
			-- In a half section a run of three or four sibling checks (Ranged, Main hand, Off hand) flows on one line
			-- when it fits there.
			-- Only where the section asks for it (section.flow): sharing nil or the page's On switch as dependsOn does
			-- not make checks siblings, and packing unrelated ones would unalign side-by-side sections.
			if not wideSection and section.flow then
				local run, j = {}, i
				while j <= #options and IsCheck(options[j]) and options[j].dependsOn == options[i].dependsOn and not (options[j].key and parents[options[j].key]) do
					run[#run + 1] = options[j]
					j = j + 1
				end
				if #run >= 3 and #run <= 4 and FlowWidth(run) <= width then
					rows[#rows + 1] = { items = run, checks = true, flow = true }
					i = j
				end
			end
			while i <= #options and IsCheck(options[i]) do
				local current = options[i]
				local slots = CheckNeed(current) > width / capacity and 2 or 1
				local family = current.key and parents[current.key]
				if family and not wideSection then
					-- A family in a half section: quarter slots when every label fits one, else one flowing line that
					-- wraps under its first child.
					Flush()
					local members, j = { current }, i + 1
					while j <= #options and IsCheck(options[j]) and options[j].dependsOn == current.key do
						members[#members + 1] = options[j]
						j = j + 1
					end
					local quarter = #members <= 4
					for _, member in ipairs(members) do if CheckNeed(member) > width / 4 then quarter = false end end
					if quarter then
						rows[#rows + 1] = { items = members, checks = true, capacity = 4 }
					else
						for _, flowRow in ipairs(FlowRows(members, width, true)) do rows[#rows + 1] = flowRow end
					end
					i = j
					break
				end
				if family or used + slots > capacity or (current.dependsOn and row.parent ~= current.dependsOn and #row.items > 0) then Flush() end
				if family then row.parent = current.key end
				-- A row that starts with a dependant keeps its siblings together (Guardians, Totems on one line).
				if #row.items == 0 and current.dependsOn then row.parent = current.dependsOn end
				row.items[#row.items + 1] = current
				used = used + slots
				i = i + 1
				if family then
					-- Its child checks join it on this row while they fit; the rest continue on the next.
					while i <= #options and IsCheck(options[i]) and options[i].dependsOn == current.key do
						local childSlots = CheckNeed(options[i]) > width / capacity and 2 or 1
						if used + childSlots > capacity then break end
						row.items[#row.items + 1] = options[i]
						used = used + childSlots
						i = i + 1
					end
					Flush()
				end
			end
			Flush()
		elseif IsWide(option) or not wideSection then
			rows[#rows + 1] = { items = { option } }
			i = i + 1
		else
			-- Two small controls share a row, one per half; a lone one takes a row of its own.
			local nextOption = options[i + 1]
			if nextOption and not IsCheck(nextOption) and not IsWide(nextOption) and Alone(option) and Alone(nextOption) then
				rows[#rows + 1] = { items = { option, nextOption }, pair = true }
				i = i + 2
			else
				rows[#rows + 1] = { items = { option } }
				i = i + 1
			end
		end
	end
	return SplitTightPairs(rows, section)
end

-- Dependants: an option whose dependsOn is the last option that is not itself a dependant.
local function Dependants(section)
	local childOf, parentKey = {}, nil
	for _, option in ipairs(section.options) do
		local child = option.dependsOn ~= nil and option.dependsOn == parentKey
		childOf[option] = child
		if not child then parentKey = option.key end
	end
	return childOf
end

Panel.PackRows = PackRows -- the harness reads how a section's rows are packed

-- Fitted label columns: per half, the longest label of the controls placed there (dependants count 20 more); a row
-- label (LK) belongs to the first.
local function LabelColumns(rows, childOf)
	local labelColumn = { 0, 0 }
	for _, row in ipairs(rows) do
		if row.lead then
			-- a block's part label (sub) sits at the column's right edge, after the row label on the same line
			labelColumn[1] = math.max(labelColumn[1], LabelWidth(row.lead) + (row.sub and (10 + LabelWidth(row.sub, 11)) or 0))
		elseif not row.checks then
			for index, option in ipairs(row.items) do
				local half = (row.pair and index == 2) and 2 or 1
				local w = LabelWidth(option.label) + (childOf[option] and 20 or 0)
				if w > labelColumn[half] then labelColumn[half] = w end
			end
		end
	end
	return labelColumn
end

-- Whether every control of a section fits when the section is given this width (half the page, beside another).
local function SectionFits(section, width)
	local rows = PackRows(section, width, true)
	local labelColumn = LabelColumns(rows, Dependants(section))
	for _, row in ipairs(rows) do
		if not row.checks then
			for index, option in ipairs(row.items) do
				local half = (row.pair and index == 2) and 2 or 1
				local room = row.pair and math.min(width, HALF) or width
				if MinRowWidth(option, 12 + labelColumn[half] + 12) > room then return false end
			end
		end
	end
	return true
end

-- Gives a row's controls back the width they overflow by: sliders first (down to a 60 track), then selects (down to
-- 100), then segmented choices their padding. Returns what is still over.
local function ShrinkToFit(controls, over)
	for _, slider in ipairs(controls.sliders) do
		if over <= 0 then return 0 end
		local cut = math.min(over, slider:GetWidth() - SLIDER_MIN)
		if cut > 0 and slider.SetTrackWidth then
			slider:SetTrackWidth(slider:GetWidth() - 46 - cut)
			over = over - cut
		end
	end
	for _, select in ipairs(controls.selects) do
		if over <= 0 then return 0 end
		local cut = math.min(over, select:GetWidth() - SELECT_MIN)
		if cut > 0 then
			select:SetWidth(select:GetWidth() - cut)
			over = over - cut
		end
	end
	for _, segmented in ipairs(controls.segments) do
		if over <= 0 then return 0 end
		local before = segmented:GetWidth()
		if segmented.SetCompact then segmented:SetCompact(true) end
		over = over - (before - segmented:GetWidth())
	end
	return over
end

--------------------------------------------------------------------------------
-- Preview fit (0.97.9; the user, 2026-10-21: an aura icon cut off at the top of Enemy plates' strip, the plates on its
-- left and right edges, things pushed out as an offset moves): every preview shows whole, centred, with margins.
--
-- What a strip shows sits on a stage: a frame of the strip's own size (CONTENT x its height) anchored by its top to the
-- strip's top, the frame each scene's Build (or a strip's own Build) gets. After each draw - a scene showing, a value
-- change (Update, RefreshPage), Test mode turning on or off - and twice a second while the strip shows, the stage's
-- shown pieces are measured in its own units: textures and lines, texts by the width and height they draw (not their
-- box), 3D models by their frame, each cut by the frames above it that clip their children (and by scroll frames). Left out: a texture covering the whole stage (a backdrop), a HIGHLIGHT texture (drawn
-- only under the pointer), anything at alpha 0 (but a frame or region marked fitKeep = true: its fade is part of the
-- picture - Fonts' Test mode keeps the lane its combat numbers rise in, an invisible texture, measured always), a
-- region or frame marked fitIgnore = true (chrome of the strip: Nameplates' size note), and any rect the game does
-- not give or gives secret (GetScaledRect: SecretWhenAnchoringSecret). The stage is then moved - and, only when moving
-- is not enough, scaled down, never so far that its smallest text would draw under FIT.MIN_TEXT (9), never under
-- FIT.MIN_SCALE - so the union of the pieces sits centred in the strip, FIT.MX (12) from its sides and FIT.MY (8)
-- from its top and bottom. Test mode's mark keeps its corner: when the fitted picture would touch it (FIT.MARK_PAD
-- around it), the fit is made again in the strip below the mark and in the strip right of it, and the one that keeps
-- the larger scale (then the smaller move) wins.
-- Calm: a scene's first fit after it shows is made at once (it is fading in); a later one moves there in 200 ms
-- ease-out (Motion: at once with Reduce motion); a move under 1 unit and a scale change under 0.01 are not made; while
-- one picture shows, the measured box only grows (stand-ins coming and going in Test mode do not make it wander) - a
-- value change, a scene showing again or Test mode turning on or off measure it fresh.
-- spec.fit = false: a strip that is not a picture but a panel laid out to the strip's own edges, with lists, scrolls
-- and buttons to click (Action bars > Bar sets, 0.98.1: moved and unable to shrink - its tile keys draw at 9 and
-- under - it was pushed past the strip's top and left edge, its title cut): never moved or scaled; while Test mode's
-- mark shows it takes the first corner the panel leaves free (MARK_CORNERS order), else the one it covers least.
-- The self-test and the harness check such a strip inside the strip itself, without the margins.
-- Panel.RefitPreview(frame): a preview that changed its picture outside Update (an item that finished loading)
-- asks for a fresh fit.
--------------------------------------------------------------------------------

local FIT = { MX = 12, MY = 8, MARK_PAD = 4, MIN_TEXT = 9, MIN_SCALE = 0.6, POLL = 0.5, MOVE = 0.2, MAX_REGIONS = 4000,
	SETTLE = 0.15 }
local Fit = {}
local fitSecret = issecretvalue or function() return false end
local MODEL_KINDS = { PlayerModel = true, Model = true, ModelScene = true, CinematicModel = true, DressUpModel = true, TabardModel = true }

-- All given values plain numbers (no nil, no secret, no NaN).
local function FitPlain(...)
	local n = select("#", ...)
	if n == 0 then return false end
	for i = 1, n do
		local v = select(i, ...)
		if type(v) ~= "number" or fitSecret(v) or v ~= v then return false end
	end
	return true
end

-- A region's rect in screen pixels (left, bottom, width, height), or nil.
local function ScaledRect(region)
	if not region.GetScaledRect then return nil end
	local ok, l, b, w, h = pcall(region.GetScaledRect, region)
	if not (ok and FitPlain(l, b, w, h)) then return nil end
	return l, b, w, h
end

local function FitCall(region, method, ...)
	local fn = region[method]
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c = pcall(fn, region, ...)
	if not ok then return nil end
	return a, b, c
end

-- A frame's regions or children as a list (empty when the game will not give them).
function Fit.List(frame, method)
	local fn = frame[method]
	if type(fn) ~= "function" then return {} end
	local ok, list = pcall(function() return { fn(frame) } end)
	return ok and list or {}
end

-- The stage's pieces: { union = { l, r, t, b }, rects = { ... }, minText } in stage units (x right, y up, from the
-- stage's top centre), or nil when nothing measurable shows. origin: measure stage's pieces in origin's units, from
-- origin's top centre, origin's size telling a backdrop (Panel.MeasureDrawn: a plate's pieces in its scene).
function Fit.Measure(stage, origin)
	local sl, sb, sw, sh = ScaledRect(origin or stage)
	local es = FitCall(origin or stage, "GetEffectiveScale")
	if not (sl and FitPlain(es) and es > 0 and sw > 0 and sh > 0) then return nil end
	local cx, top = sl + sw / 2, sb + sh
	local union, rects, minText, count = nil, {}, nil, 0
	-- clip: what the frames above it that clip their children leave of the screen ({ l, b, r, t }, screen pixels)
	local function Add(l, b, w, h, clip)
		if clip then
			local r, t = math.min(l + w, clip.r), math.min(b + h, clip.t)
			l, b = math.max(l, clip.l), math.max(b, clip.b)
			w, h = r - l, t - b
			if w < 0.5 or h < 0.5 then return end -- cut away whole
		end
		local rect = { l = (l - cx) / es, r = (l + w - cx) / es, t = (b + h - top) / es, b = (b - top) / es }
		rects[#rects + 1] = rect
		if union then
			union.l, union.r = math.min(union.l, rect.l), math.max(union.r, rect.r)
			union.t, union.b = math.max(union.t, rect.t), math.min(union.b, rect.b)
		else
			union = { l = rect.l, r = rect.r, t = rect.t, b = rect.b }
		end
	end
	local function Piece(region, alpha, clip)
		if rawget(region, "fitIgnore") then return end
		local shown = FitCall(region, "IsShown")
		if fitSecret(shown) or shown ~= true then return end
		local a = FitCall(region, "GetAlpha")
		alpha = alpha * (FitPlain(a) and a or 1)
		if alpha < 0.02 and not rawget(region, "fitKeep") then return end
		local kind = FitCall(region, "GetObjectType")
		if kind ~= "Texture" and kind ~= "FontString" and kind ~= "Line" then return end
		local l, b, w, h = ScaledRect(region)
		if not l or w < 0.5 or h < 0.5 then return end
		if kind == "FontString" then
			local text = FitCall(region, "GetText")
			if type(text) == "nil" or (not fitSecret(text) and text == "") then return end
			local res = FitCall(region, "GetEffectiveScale")
			if FitPlain(res) then
				-- The text as drawn inside its box: its own width and height, placed by its justification.
				local tw, th = FitCall(region, "GetStringWidth"), FitCall(region, "GetStringHeight")
				if FitPlain(tw) and tw > 0 and tw * res < w then
					local pw, justify = tw * res, FitCall(region, "GetJustifyH")
					if justify == "LEFT" then w = pw elseif justify == "RIGHT" then l, w = l + w - pw, pw else l, w = l + (w - pw) / 2, pw end
				end
				if FitPlain(th) and th > 0 and th * res < h then
					local ph, justify = th * res, FitCall(region, "GetJustifyV")
					if justify == "TOP" then b, h = b + h - ph, ph elseif justify == "BOTTOM" then h = ph else b, h = b + (h - ph) / 2, ph end
				end
				local _, size = FitCall(region, "GetFont")
				if FitPlain(size) and size > 0 then
					local drawn = size * res / es
					if not minText or drawn < minText then minText = drawn end
				end
			end
		else
			if kind == "Texture" and FitCall(region, "GetDrawLayer") == "HIGHLIGHT" then return end
			if w >= sw * 0.9 and h >= sh * 0.9 then return end -- a backdrop, not a piece
		end
		Add(l, b, w, h, clip)
	end
	local function Walk(frame, alpha, depth, clip)
		count = count + 1
		if depth > 14 or count > FIT.MAX_REGIONS then return end
		for _, region in ipairs(Fit.List(frame, "GetRegions")) do
			count = count + 1
			if count > FIT.MAX_REGIONS then return end
			if type(region) == "table" then Piece(region, alpha, clip) end
		end
		for _, child in ipairs(Fit.List(frame, "GetChildren")) do
			local shown = type(child) == "table" and not rawget(child, "fitIgnore") and FitCall(child, "IsShown")
			if shown and not fitSecret(shown) and shown == true then
				local a = FitCall(child, "GetAlpha")
				local childAlpha = alpha * (FitPlain(a) and a or 1)
				-- fitKeep: a frame whose fade is part of the picture (Test mode's play on Chat and screen) counts at its full
				-- place whatever its alpha now
				if rawget(child, "fitKeep") then childAlpha = math.max(childAlpha, 1) end
				if childAlpha >= 0.02 then
					if MODEL_KINDS[FitCall(child, "GetObjectType") or ""] then
						local l, b, w, h = ScaledRect(child)
						if l and w >= 0.5 and h >= 0.5 then Add(l, b, w, h, clip) end
					end
					local childClip = clip
					-- a scroll frame always clips what it scrolls (Bar sets' tiles and list), whatever DoesClipChildren says
					local clips = FitCall(child, "DoesClipChildren")
					if (not fitSecret(clips) and clips == true) or FitCall(child, "GetObjectType") == "ScrollFrame" then
						local l, b, w, h = ScaledRect(child)
						if l then
							childClip = { l = l, b = b, r = l + w, t = b + h }
							if clip then
								childClip.l, childClip.b = math.max(childClip.l, clip.l), math.max(childClip.b, clip.b)
								childClip.r, childClip.t = math.min(childClip.r, clip.r), math.min(childClip.t, clip.t)
							end
						end
					end
					Walk(child, childAlpha, depth + 1, childClip)
				end
			end
		end
	end
	Walk(stage, 1, 0) -- the stage's own alpha is the scene's cross-fade: left out
	if not union then return nil end
	return { union = union, rects = rects, minText = minText }
end

-- The scale and the place (X, Y: the stage's top centre from the strip's, strip units, y up) that put the measured
-- picture centred in the strip's margins, and the corner Test mode's mark takes ("TOPLEFT" unless that one is taken).
-- With the mark on and the picture under it, in this order: the picture moved (not shrunk) into the room below the mark
-- or right of it; the mark moved to another corner the picture leaves free; the picture shrunk into one of those rooms
-- (never under its floor); else the corner it covers least.
local MARK_CORNERS = { "TOPLEFT", "BOTTOMLEFT", "BOTTOMRIGHT", "TOPRIGHT" } -- top right last: Nameplates' size note

-- A function giving the mark's rect in a corner of pv's strip (8, 6 from its edges, FIT.MARK_PAD around it; strip
-- units from its top centre), or nil when the mark has no plain size.
function Fit.MarkAt(pv)
	local W, H = CONTENT, pv.height or PREVIEW
	local mw, mh = pv.mark:GetWidth(), pv.mark:GetHeight()
	if not FitPlain(mw, mh) then return nil end
	local pad = FIT.MARK_PAD
	return function(corner)
		local left = corner:find("LEFT") ~= nil
		local top = corner:find("TOP") ~= nil
		local l = left and (-W / 2 + 8) or (W / 2 - 8 - mw)
		local t = top and -6 or (-H + 6 + mh)
		return { l = l - pad, r = l + mw + pad, t = t + pad, b = t - mh - pad }
	end
end

-- The area of the measured pieces, placed at scale ts and top centre tx, ty, under the mark's rect m.
function Fit.Cover(measured, m, ts, tx, ty)
	local area = 0
	for _, r in ipairs(measured.rects) do
		local l, rr, t, b = ts * r.l + tx, ts * r.r + tx, ts * r.t + ty, ts * r.b + ty
		local w, h = math.min(rr, m.r) - math.max(l, m.l), math.min(t, m.t) - math.max(b, m.b)
		if w > 0 and h > 0 then area = area + w * h end
	end
	return area
end

-- A strip that is not moved (spec.fit = false): the first corner its unmoved pieces leave free, else the one they
-- cover least.
function Fit.FreeCorner(pv, measured)
	local MarkAt = Fit.MarkAt(pv)
	if not (MarkAt and measured) then return "TOPLEFT" end
	local least, corner = math.huge, "TOPLEFT"
	for _, name in ipairs(MARK_CORNERS) do
		local area = Fit.Cover(measured, MarkAt(name), 1, 0, 0)
		if area == 0 then return name end
		if area < least then least, corner = area, name end
	end
	return corner
end

function Fit.Target(pv, measured, markOn)
	local W, H = CONTENT, pv.height or PREVIEW
	local u = measured.union
	local nw, nh = math.max(1, u.r - u.l), math.max(1, u.t - u.b)
	local floor = FIT.MIN_SCALE
	if measured.minText then floor = math.max(floor, math.min(1, FIT.MIN_TEXT / measured.minText)) end
	local function Into(box)
		local s = math.min(1, (box.r - box.l) / nw, (box.t - box.b) / nh)
		s = math.max(s, floor)
		local fits = s * nw <= box.r - box.l + 0.5 and s * nh <= box.t - box.b + 0.5
		return s, (box.l + box.r) / 2 - s * (u.l + u.r) / 2, (box.t + box.b) / 2 - s * (u.t + u.b) / 2, fits
	end
	local box = { l = -W / 2 + FIT.MX, r = W / 2 - FIT.MX, t = -FIT.MY, b = -H + FIT.MY }
	local s, X, Y = Into(box)
	if not (markOn and pv.mark) then return s, X, Y, "TOPLEFT" end
	local MarkAt = Fit.MarkAt(pv)
	if not MarkAt then return s, X, Y, "TOPLEFT" end
	local function Cover(m, ts, tx, ty) return Fit.Cover(measured, m, ts, tx, ty) end
	local m = MarkAt("TOPLEFT")
	if Cover(m, s, X, Y) == 0 then return s, X, Y, "TOPLEFT" end
	local rooms = {}
	for _, room in ipairs({ { l = box.l, r = box.r, t = m.b, b = box.b }, { l = m.r, r = box.r, t = box.t, b = box.b } }) do
		local cs, cx, cy, fits = Into(room)
		if fits and Cover(m, cs, cx, cy) == 0 then rooms[#rooms + 1] = { s = cs, x = cx, y = cy, move = math.abs(cx - X) + math.abs(cy - Y) } end
	end
	table.sort(rooms, function(a, b) if math.abs(a.s - b.s) > 0.001 then return a.s > b.s end return a.move < b.move end)
	if rooms[1] and rooms[1].s >= s - 0.001 then return rooms[1].s, rooms[1].x, rooms[1].y, "TOPLEFT" end
	for i = 2, #MARK_CORNERS do
		if Cover(MarkAt(MARK_CORNERS[i]), s, X, Y) == 0 then return s, X, Y, MARK_CORNERS[i] end
	end
	if rooms[1] then return rooms[1].s, rooms[1].x, rooms[1].y, "TOPLEFT" end
	local least, corner = math.huge, "TOPLEFT"
	for _, name in ipairs(MARK_CORNERS) do
		local area = Cover(MarkAt(name), s, X, Y)
		if area < least then least, corner = area, name end
	end
	return s, X, Y, corner
end

-- Whether the measured pieces at scale s and top centre X, Y lie inside the strip's margins (FIT.MX, FIT.MY; a quarter
-- unit of slack).
function Fit.Within(pv, measured, s, X, Y)
	local u = measured and measured.union
	if not (u and FitPlain(s, X, Y)) then return true end
	local W, H = CONTENT, pv.height or PREVIEW
	return s * u.l + X >= -W / 2 + FIT.MX - 0.25 and s * u.r + X <= W / 2 - FIT.MX + 0.25
		and s * u.t + Y <= -FIT.MY + 0.25 and s * u.b + Y >= -H + FIT.MY - 0.25
end

-- Test mode's mark in a corner of its strip, 8, 6 from its edges.
function Fit.Mark(pv, corner)
	if not pv.mark or pv.markCorner == corner then return end
	pv.markCorner = corner
	local x = corner:find("LEFT") and 8 or -8
	local y = corner:find("TOP") and -6 or 6
	pv.mark:ClearAllPoints()
	pv.mark:SetPoint(corner, pv.frame, corner, x, y)
end

-- The stage at scale s with its top centre at X, Y (strip units); grow: the strip's width over CONTENT while it grows
-- out of an overlay's frame (Panel.CloseOverlay), the picture growing with it.
function Fit.Place(pv, stage, s, X, Y)
	stage.fitNow = { s = s, x = X, y = Y }
	local k = pv.fitGrow or 1
	stage:SetScale(s * k)
	stage:ClearAllPoints()
	stage:SetPoint("TOP", pv.frame, "TOP", X / s, Y / s)
end

-- Measures the stage and moves it where its picture fits. fresh: the measured box starts again (else it only grows).
function Fit.Stage(pv, stage, fresh)
	if not stage:IsVisible() then return end
	if pv.spec.fit == false then
		-- a panel laid out to the strip's edges: never moved; the mark in a corner it leaves free (looked at again on the
		-- poll, not every frame: placed)
		stage.fit = stage.fit or {}
		stage.fit.placed = true
		if pv.mark and pv.mark:IsShown() then Fit.Mark(pv, Fit.FreeCorner(pv, Fit.Measure(stage))) end
		return
	end
	local fit = stage.fit
	if not fit then fit = {} stage.fit = fit end
	local measured = Fit.Measure(stage)
	if measured and not fresh and fit.measured then
		local u, old = measured.union, fit.measured.union
		u.l, u.r, u.t, u.b = math.min(u.l, old.l), math.max(u.r, old.r), math.max(u.t, old.t), math.min(u.b, old.b)
		for i = 1, math.min(#fit.measured.rects, 600) do measured.rects[#measured.rects + 1] = fit.measured.rects[i] end
		if fit.measured.minText and (not measured.minText or fit.measured.minText < measured.minText) then measured.minText = fit.measured.minText end
	end
	if measured then fit.measured = measured elseif fresh then fit.measured = nil end
	fit.at = GetTime()
	if not fit.measured then return end
	local s, X, Y, corner = Fit.Target(pv, fit.measured, pv.mark and pv.mark:IsShown())
	Fit.Mark(pv, corner)
	-- a preview that says its own scale (Nameplates' "Scaled to fit") is told the fit's
	local told = rawget(stage, "OnFitScale")
	if type(told) == "function" and stage.fitTold ~= s then
		stage.fitTold = s
		pcall(told, stage, s)
	end
	local now = stage.fitNow
	-- 0.98.9 (self-test options.previews.fit: Fonts in Test mode "a piece 0.9 outside the strip's margins"): a small
	-- change is let be only while the picture where it stands is still inside the margins - the measured box grows as
	-- the stand-ins rise, and a target under 1 unit away left the grown box that far past the margin.
	if now and fit.placed and math.abs(now.s - s) < 0.01 and math.abs(now.x - X) < 1 and math.abs(now.y - Y) < 1
		and (Fit.Within(pv, fit.measured, now.s, now.x, now.y) or not Fit.Within(pv, fit.measured, s, X, Y)) then return end
	if not (now and fit.placed) then
		fit.placed = true
		Motion.Stop(stage, "fit")
		Fit.Place(pv, stage, s, X, Y)
		return
	end
	local fs, fx, fy = now.s, now.x, now.y
	Motion.Run(stage, "fit", FIT.MOVE, 0, function(p)
		Fit.Place(pv, stage, fs + (s - fs) * p, fx + (X - fx) * p, fy + (Y - fy) * p)
	end, nil, Motion.EaseOut)
end

-- Every stage of a strip: its scenes', or its own.
function Fit.Stages(pv)
	local list = {}
	if pv.sceneFrames then
		for _, frame in pairs(pv.sceneFrames) do list[#list + 1] = frame end
	elseif pv.stage then
		list[1] = pv.stage
	end
	return list
end

-- A stage for pv: the strip's size, its top at the strip's top, unmoved until its first fit.
function Fit.NewStage(pv)
	local stage = CreateFrame("Frame", nil, pv.frame)
	stage:SetSize(CONTENT, pv.height or PREVIEW)
	stage:SetPoint("TOP", pv.frame, "TOP", 0, 0)
	stage.fitPv = pv
	return stage
end

-- The stage starts showing (a scene switched to, the strip started): its next fit is made at once (it fades in then).
function Fit.Showing(stage)
	if stage and stage.fit then stage.fit.placed = false end
end

-- What a frame of a preview draws, measured as the fit measures a stage (see "Preview fit"): { union, rects, minText }
-- in origin's units (x right, y up, from origin's top centre), or nil (nothing the game gives a plain rect for). A
-- preview that lays its own parts out by what is drawn reads it: S.Arrange's captions (CastTimerStyles.lua).
function Panel.MeasureDrawn(frame, origin)
	local ok, measured = pcall(Fit.Measure, frame, origin or frame)
	return ok and measured or nil
end

-- Guarded: a fit that fails says so once and the strip stays as it is.
local fitFailed = false
function Fit.Safe(pv, stage, fresh)
	local ok, err = pcall(Fit.Stage, pv, stage, fresh)
	if not ok and not fitFailed then
		fitFailed = true
		ns.HandleError(err)
	end
end

-- Every visible stage of pv, now (fresh: measured again from nothing).
function Fit.All(pv, fresh)
	if not pv then return end
	for _, stage in ipairs(Fit.Stages(pv)) do
		if stage:IsVisible() then Fit.Safe(pv, stage, fresh) end
	end
end

-- While the open page's strip shows: a stage not fitted since it showed is fitted on the next frame, every stage
-- again every FIT.POLL (its box only growing), and a fresh fit asked for with Fit.Soon after FIT.SETTLE.
local fitPoller = CreateFrame("Frame")
fitPoller:Hide()
local fitElapsed = 0
fitPoller:SetScript("OnUpdate", function(self, elapsed)
	local pv = current and current.pv
	if not (pv and pv.frame:IsVisible()) then self:Hide() return end
	fitElapsed = fitElapsed + elapsed
	local due = fitElapsed >= FIT.POLL
	if due then fitElapsed = 0 end
	local fresh = pv.fitFreshAt and GetTime() >= pv.fitFreshAt
	if fresh then pv.fitFreshAt = nil end
	for _, stage in ipairs(Fit.Stages(pv)) do
		if stage:IsVisible() then
			if fresh or not (stage.fit and stage.fit.placed) then Fit.Safe(pv, stage, true)
			elseif due then Fit.Safe(pv, stage, false) end
		end
	end
end)

function Fit.Watch() fitPoller:Show() end

-- A fresh fit of pv's stages shortly (Test mode's stand-ins starting or stopping).
function Fit.Soon(pv)
	if not pv then return end
	pv.fitFreshAt = GetTime() + FIT.SETTLE
	fitPoller:Show()
end

--------------------------------------------------------------------------------
-- Preview scenes: the strip shows what the row under the pointer changes
--
-- A page's preview may name scenes; a section or option says which one it belongs to (see the header). Each scene
-- is a frame of its own over the strip, built the first time it is wanted. Switching cross-fades in place: the new
-- scene fades in (200 ms, ease-out), the old one out a little faster (140 ms), neither moves (docs/DESIGN.md,
-- "Motion rules the user set"). A value change never replays anything: the scene's Update redraws it where it is.
-- Hover waits a beat before it switches (the pointer crossing rows on its way does not flicker the strip), and
-- leaving the rows goes back to the page's default scene only after a pause.
--------------------------------------------------------------------------------

local SCENE_IN, SCENE_OUT = 0.2, 0.14
local SCENE_HOVER_DELAY = 0.12  -- the pointer rests on a row this long before its scene shows
local SCENE_RETURN_DELAY = 0.45 -- after leaving the rows, this long before the default scene comes back
local SCENE_CHANGED_HOLD = 1.5  -- a value changed without the pointer on a row (a menu, a colour picker): shown this long

-- A module's preview strip (menu v3: one per module, made the first time a tab of it shows, and shown by whichever
-- page and tab show that module - a module's Build runs once): pv = { id, spec (the module's page.preview), frame,
-- height, sceneFrames, sceneLive, baseDefault, sceneDefault (the open tab's default: tab.scene, else the module's),
-- scene, sceneToken, sceneHovered }. Every function below takes a pv.
local function SceneSpec(pv, name)
	local preview = pv.spec
	if name == "default" then
		return { Build = preview.Build, OnShow = preview.OnShow, OnHide = preview.OnHide, Update = preview.Update }
	end
	return preview.scenes and preview.scenes[name]
end

local function SceneFrame(pv, name)
	local frame = pv.sceneFrames[name]
	if frame or not SceneSpec(pv, name) then return frame end
	frame = Fit.NewStage(pv) -- the strip's size, moved by the fit (see "Preview fit")
	frame:Hide()
	pv.sceneFrames[name] = frame
	local spec = SceneSpec(pv, name)
	if spec.Build then
		local ok, err = pcall(spec.Build, frame)
		if not ok then
			ns.HandleError(err)
			ns.Print(("preview scene '%s' could not be built: %s"):format(name, tostring(err)))
		end
	end
	return frame
end

function UpdateScene(pv)
	if not pv then return end
	if not pv.sceneFrames then
		-- a strip without scenes: its module redraws it; the fit follows
		if pv.stage then Fit.All(pv, true) end
		return
	end
	local name = pv.scene
	local spec = name and SceneSpec(pv, name)
	local frame = name and pv.sceneFrames[name]
	if spec and spec.Update and frame then spec.Update(frame) end
	if frame then Fit.Safe(pv, frame, true) end -- skipped while it is not visible yet (SwitchScene fits it after its Show)
end

local function StopScene(pv, name)
	if not pv.sceneLive[name] then return end
	pv.sceneLive[name] = nil
	local spec = SceneSpec(pv, name)
	if spec and spec.OnHide then spec.OnHide() end
end

-- instant: no cross-fade (the page is just opening).
local function SwitchScene(pv, name, instant)
	if not (pv and pv.sceneFrames) then return end
	name = name or pv.sceneDefault
	if not SceneSpec(pv, name) then name = pv.sceneDefault end
	if pv.scene == name then return end
	local frame = SceneFrame(pv, name)
	if not frame then return end
	local oldName = pv.scene
	local old = oldName and pv.sceneFrames[oldName]
	pv.scene = name
	local spec = SceneSpec(pv, name)
	if not pv.sceneLive[name] then
		pv.sceneLive[name] = true
		if spec.OnShow then spec.OnShow() end
	end
	UpdateScene(pv) -- drawn with the current values before it shows
	local wasShown = frame:IsShown()
	if not wasShown then Fit.Showing(frame) end
	frame:Show()
	if pv.spec.Scene then pv.spec.Scene(name) end
	Fit.Safe(pv, frame, true)
	Fit.Watch()
	if instant then
		Motion.Stop(frame, "scene")
		frame:SetAlpha(1)
		if old then
			Motion.Stop(old, "scene")
			old:Hide()
			StopScene(pv, oldName)
		end
		return
	end
	local from = wasShown and frame:GetAlpha() or 0
	frame:SetAlpha(from)
	Motion.Run(frame, "scene", SCENE_IN, 0, function(p) frame:SetAlpha(from + (1 - from) * p) end, nil, Motion.EaseOut)
	if old then
		local oldFrom = old:GetAlpha()
		Motion.Run(old, "scene", SCENE_OUT, 0, function(p) old:SetAlpha(oldFrom * (1 - p)) end, function()
			old:Hide()
			if pv.scene ~= oldName then StopScene(pv, oldName) end
		end, Motion.EaseOut)
	end
end

-- The strip opens (or closes) on its default scene, with nothing else running.
local function ResetScenes(pv, opening)
	if not (pv and pv.sceneFrames) then return end
	pv.sceneToken = (pv.sceneToken or 0) + 1
	pv.sceneHovered = false
	for name, frame in pairs(pv.sceneFrames) do
		Motion.Stop(frame, "scene")
		frame:Hide()
		StopScene(pv, name)
	end
	pv.scene = nil
	if opening then SwitchScene(pv, nil, true) end
end

-- A dropdown's list or the colour picker open from a row: the pointer is off the rows, but the row is still in use.
local function SceneHeld()
	return Widgets.MenuOpen and Widgets.MenuOpen() or false
end

-- Whether this strip is the open page's.
local function PreviewOnScreen(pv) return current ~= nil and current.pv == pv end

local function ReturnScene(pv, delay)
	pv.sceneToken = (pv.sceneToken or 0) + 1
	local token = pv.sceneToken
	local function Check()
		if pv.sceneToken ~= token or not PreviewOnScreen(pv) then return end
		if SceneHeld() then C_Timer.After(SCENE_RETURN_DELAY, Check) return end
		SwitchScene(pv, nil)
	end
	C_Timer.After(delay, Check)
end

-- The pointer is on a row (or one of its controls) whose scene is `name` (nil: the tab's default).
local function HoverScene(pv, name)
	if not (pv and pv.sceneFrames) or pv.testLocked then return end -- the test scene holds while the tests run
	pv.sceneToken = (pv.sceneToken or 0) + 1
	pv.sceneHovered = true
	name = name or pv.sceneDefault
	if name == pv.scene then return end
	local token = pv.sceneToken
	C_Timer.After(SCENE_HOVER_DELAY, function()
		if pv.sceneToken == token and PreviewOnScreen(pv) then SwitchScene(pv, name) end
	end)
end

local function LeaveScene(pv)
	if not (pv and pv.sceneFrames) then return end
	pv.sceneHovered = false
	ReturnScene(pv, SCENE_RETURN_DELAY)
end

-- A value of a row with scene `name` changed: that scene shows at once (it is redrawn in place by RefreshPage).
local function ChangedScene(pv, name)
	if not (pv and pv.sceneFrames) or pv.testLocked then return end -- the test scene holds (it is redrawn in place)
	SwitchScene(pv, name)
	if not pv.sceneHovered then ReturnScene(pv, SCENE_CHANGED_HOLD) end
end

-- Which scene is under the pointer is polled, not taken from OnEnter: a row's controls (choice segments, slider
-- thumbs, a dropdown's button) are mouse frames of their own, and their OnEnter never reaches the row (the user,
-- 2026-09-28: the scene showed on a section's background but not over its options). A few times a second, only
-- while a tab with scenes is open: the option area under the pointer, else its section, else none. The regions are
-- the open tab's (page.scenesOf[tab], filled by BuildSection).
local POLL = 0.08
local scenePoller = CreateFrame("Frame")
scenePoller:Hide()
local pollElapsed = 0

local function Under(regions)
	for _, entry in ipairs(regions) do
		if entry.region:IsVisible() and entry.region:IsMouseOver() then return entry end
	end
end

-- One look under the pointer; false when there is no tab with scenes to look at.
local function PollScenesNow()
	local page = current
	local scenes = page and page.scenesOf and page.scenesOf[page.tab]
	if not (scenes and page.pv and page.pv.sceneFrames and page.frame:IsVisible()) then return false end
	local hit
	if page.scrollFrame and page.scrollFrame:IsMouseOver() then
		hit = Under(scenes.regions) or Under(scenes.sections)
	end
	if hit ~= page.sceneHit then
		page.sceneHit = hit
		if hit then HoverScene(page.pv, hit.scene) else LeaveScene(page.pv) end
	end
	return true
end

scenePoller:SetScript("OnUpdate", function(self, elapsed)
	pollElapsed = pollElapsed + elapsed
	if pollElapsed < POLL then return end
	pollElapsed = 0
	if not PollScenesNow() then self:Hide() end
end)

local function PollScenes(page)
	page.sceneHit = nil
	pollElapsed = 0
	scenePoller:SetShown((page.pv and page.pv.sceneFrames and page.scenesOf[page.tab]) ~= nil)
end

-- Which scene a row belongs to: the option's own `preview` (a string; a function there is the sound speaker), else
-- its section's.
local function SceneOf(section, option, parentOption)
	for _, source in ipairs({ option, parentOption or false }) do
		if source and type(source.preview) == "string" then return source.preview end
	end
	return type(section.preview) == "string" and section.preview or nil
end

-- A value as its row shows it, for the changed dot's "Default: X"; a slider's number with its unit ("30%", "40 yd").
local function ValueText(option, value)
	if option.type == "check" then return value and "On" or "Off" end
	if option.type == "choice" or option.type == "select" then
		local choices = type(option.choices) == "function" and option.choices() or option.choices
		for _, choice in ipairs(type(choices) == "table" and choices or {}) do
			if Same(choice.value, value) then return choice.label end
		end
	end
	if type(value) == "number" then
		local text = value == math.floor(value) and tostring(value) or (("%.2f"):format(value):gsub("0+$", ""))
		-- a slider's unit (option.unit = "%" / " yd"), as its row's spec gives it
		if option.type == "slider" and type(option.unit) == "string" then text = text .. option.unit end
		return text
	end
	if type(value) == "table" then return "a colour" end
	return tostring(value)
end
Panel.ValueText = ValueText

-- The changed dot (wave 1, docs/mockups/wave1.html): 6 units, accent, centred at x 3 of the row's cell (0.87.28: was 8,
-- 1 unit from a checkbox at x 12 - report 2026-10-11), only while the row
-- differs from its default. Hover: "Changed / Default: X / Click to reset"; a click resets the row (as a right-click
-- does), the dot fades out in 120 ms and the section's "N changed" follows in place.
-- The button (its hit area) starts at the cell's left edge and is 9 wide, the disc and ring centred at x 3 inside it
-- (0.95.2: a 12-wide button centred on x 3 reached 3 units left of every row; the self-test measured it on Reminders).
local DOT_FILE = Style.MEDIA .. "Map\\Dot.png"
local DOT_X = 3
local function ChangedDot(region, option, defaultsOf, Reset)
	local dot = CreateFrame("Button", nil, region)
	dot:SetSize(9, 12)
	dot:SetPoint("LEFT", region, "LEFT", 0, 0)
	dot:SetFrameLevel(region:GetFrameLevel() + 5)
	dot.disc = dot:CreateTexture(nil, "OVERLAY")
	dot.disc:SetSize(6, 6)
	dot.disc:SetPoint("CENTER", dot, "LEFT", DOT_X, 0)
	dot.disc:SetTexture(DOT_FILE)
	dot.disc:SetVertexColor(Style.Color("accent"))
	dot.ring = dot:CreateTexture(nil, "ARTWORK")
	dot.ring:SetSize(10, 10)
	dot.ring:SetPoint("CENTER", dot, "LEFT", DOT_X, 0)
	dot.ring:SetTexture(DOT_FILE)
	local r, g, b = Style.Color("accent")
	dot.ring:SetVertexColor(r, g, b, 0.25)
	dot.ring:Hide()
	dot:Hide()
	dot:SetScript("OnEnter", function(self)
		self.ring:Show()
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine("Changed", 1, 1, 1)
		if option.key then
			GameTooltip:AddLine("Default: " .. ValueText(option, defaultsOf(option)[option.key]), 0.86, 0.87, 0.88)
		elseif option.defaultText then -- an option standing for several settings (option.keys) says its default itself
			GameTooltip:AddLine("Default: " .. option.defaultText, 0.86, 0.87, 0.88)
		end
		GameTooltip:AddLine("Click to reset", 0.52, 0.54, 0.57)
		GameTooltip:Show()
	end)
	dot:SetScript("OnLeave", function(self) self.ring:Hide() GameTooltip:Hide() end)
	dot:SetScript("OnClick", function(self)
		self.ring:Hide()
		GameTooltip:Hide()
		Reset()
	end)
	function dot:SetChanged(changed)
		if changed then
			if not self.changed or not self:IsShown() then
				Motion.Stop(self, "fade")
				self:SetAlpha(1)
				self:Show()
			end
		elseif self.changed and self:IsShown() then
			local from = self:GetAlpha()
			Motion.Run(self, "fade", 0.12, 0, function(p) self:SetAlpha(from * (1 - p)) end, function() self:Hide() self:SetAlpha(1) end)
		else
			self:Hide()
		end
		self.changed = changed
	end
	return dot
end

-- Row-label rows (LK) whose checks do not fit one line of the section's slot grid wrap onto more lines: the label on
-- the first, no hairline between them, as many checks to a line as every such row of the section can hold (2026-10-12,
-- the options text fit: Big buffs' "Kinds" put four checks in 123-unit slots and cut "Their own defensives" and "Your
-- ticked cooldowns"; Friendly plates' "Show" cut "Your group can dispel"). Spell-list blocks keep their own lines.
local function WrapLeadRows(rows, section, width)
	local leadSlots = 0
	for _, row in ipairs(rows) do
		if row.block then return rows end
		if row.lead then leadSlots = math.max(leadSlots, #row.items) end
	end
	if leadSlots < 2 then return rows end
	local labelColumn = LabelColumns(rows, Dependants(section))
	local startX = 12 + labelColumn[1] + 12
	local function Fits(perLine)
		local slot = math.min(180, math.floor((width - 12 - startX) / perLine))
		for _, row in ipairs(rows) do
			if row.lead then
				for index, option in ipairs(row.items) do
					local column = (index - 1) % perLine
					-- the last check of a line runs to the row's end (BuildSection)
					local last = column == perLine - 1 or index == #row.items
					local room = last and (width - (startX + column * slot) + 12) or slot
					if CheckNeed(option) > room then return false end
				end
			end
		end
		return true
	end
	local perLine = leadSlots
	while perLine > 1 and not Fits(perLine) do perLine = perLine - 1 end
	if perLine == leadSlots then return rows end
	local out = {}
	for _, row in ipairs(rows) do
		if row.lead and #row.items > perLine then
			for start = 1, #row.items, perLine do
				local line = { checks = true, lead = "", cont = true }
				if start == 1 then
					line = {}
					for field, value in pairs(row) do line[field] = value end
				end
				line.items = {}
				for index = start, math.min(#row.items, start + perLine - 1) do line.items[#line.items + 1] = row.items[index] end
				out[#out + 1] = line
			end
		else
			out[#out + 1] = row
		end
	end
	return out
end

-- A section is bound to its own module (menu v3: section.module, the composed tab's; else the page's first module):
-- its keys, Reset, dots, defaults and every row's SetOption are that module's (an option.module still wins).
local function BuildSection(page, parent, section, x, y, width, first)
	local mod = section.module or page.firstModule
	local rows = WrapLeadRows(PackRows(section, width), section, width)
	local top = first and 4 or SECTION_GAP
	local holder = CreateFrame("Frame", nil, parent) -- header + rows, one unit for the entrance animation
	holder:SetPoint("TOPLEFT", x, -(y + top))
	holder:SetSize(width, SECTION_HEAD + #rows * ROW)
	page.risers[#page.risers + 1] = holder
	-- the section's own scene between its rows (its title, the gaps); nil there is the page's default
	if page.buildScenes then page.buildScenes.sections[#page.buildScenes.sections + 1] = { region = holder, scene = SceneOf(section, {}) } end

	-- A calm blue title, the rule after it in the same blue, faint (the user, 2026-09-28: sections apart at a glance).
	local title = Style.Text(holder, 14, "heading")
	title:SetPoint("LEFT", holder, "TOPLEFT", 0, -SECTION_HEAD / 2)
	title:SetText(section.title)
	local rule = Style.Solid(holder, "BORDER", "heading", 0.22)
	rule:SetPoint("LEFT", title, "RIGHT", 10, 0)
	rule:SetPoint("RIGHT", holder, "TOPRIGHT", 0, -SECTION_HEAD / 2)
	rule:SetHeight(1)
	-- "2 changed · Reset" at the right end, only while something differs from the defaults (RefreshPage). Keys are
	-- { module id, key }: an option may keep its value in another module's settings (option.module).
	local keys = {}
	for _, option in ipairs(section.options) do
		if option.key then keys[#keys + 1] = { option.module or mod, option.key } end
		for _, extra in ipairs(option.with or {}) do if extra.key then keys[#keys + 1] = { extra.module or mod, extra.key } end end
		for _, key in ipairs(option.keys or {}) do keys[#keys + 1] = { mod, key } end
	end
	local sectionReset = CreateFrame("Button", nil, holder)
	sectionReset.text = Style.Text(sectionReset, 11, "muted")
	sectionReset.text:SetPoint("RIGHT")
	sectionReset.text:SetText("Reset")
	sectionReset:SetSize(math.ceil(sectionReset.text:GetStringWidth()) + 2, 16)
	sectionReset:SetPoint("RIGHT", holder, "TOPRIGHT", 0, -SECTION_HEAD / 2)
	sectionReset:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	sectionReset:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	local sectionTab = page.buildTab
	sectionReset:SetScript("OnClick", function() ns.ByPlayer(function()
		local waits = SwitchWaits(page, sectionTab)
		for _, ref in ipairs(keys) do
			if not (waits and ref[2] == "enabled") then ns.ResetOption(ref[1], ref[2]) end
		end
		-- an option kept in another module's settings tells its own page too (Reminders' ammo rows: their reset)
		for _, option in ipairs(section.options) do if option.module and option.reset then option.reset() end end
		RefreshPage(page)
	end) end)
	sectionReset:Hide()
	local meta = Style.Text(holder, 11, "muted")
	meta:SetPoint("RIGHT", sectionReset, "LEFT", -4, 0)
	meta:Hide()
	-- The section's own meta text (section.meta, a string or a function): who the section is for ("Hunters, warlocks",
	-- faint) or a fact of the whole section ("Play in combat too", metaColor = "muted"); before "N changed · Reset".
	local headText, headMeta
	if section.meta then
		-- (2026-11-24 BugSack: "bad argument #1 to SetText" - a meta function that answered nil, the Bank's realm before the
		-- game names it, fell back to the function itself)
		headMeta = MetaText(section.meta)
		headText = Style.Text(holder, 11, section.metaColor or "faint")
		headText:SetPoint("RIGHT", holder, "TOPRIGHT", 0, -SECTION_HEAD / 2)
		headText:SetWordWrap(false)
		headText:SetText(headMeta or "")
	end
	-- The header as a cell of its own: what the options search marks when it opens a section.
	local headCell = CreateFrame("Frame", nil, holder)
	headCell:SetPoint("TOPLEFT")
	headCell:SetPoint("TOPRIGHT")
	headCell:SetHeight(SECTION_HEAD)
	page.sectionMeta = page.sectionMeta or {}
	page.sectionMeta[#page.sectionMeta + 1] = { keys = keys, meta = meta, headText = headText, reset = sectionReset, rule = rule, title = title, holder = holder, headHeight = SECTION_HEAD,
		source = section.source or section, cell = headCell, y = y + top, tab = page.buildTab, module = mod }

	local childOf = Dependants(section)
	local halfWidth = width >= CONTENT - 1 and HALF or width
	local labelColumn = LabelColumns(rows, childOf)
	-- Row-label rows (LK) share one slot grid, sized for the longest of them.
	local leadSlots = 0
	for _, row in ipairs(rows) do if row.lead then leadSlots = math.max(leadSlots, #row.items) end end

	local rowTab = page.buildTab -- the tab these rows are on (a switch row waits for combat by it)
	local function Hookup(region, option, hover)
		local scene = SceneOf(section, option)
		-- A right-click anywhere on the option (or its changed dot, or its control's own reset) puts it back to its
		-- default: the player's edit (ns.ByPlayer).
		local function ResetNow()
			if option.key and option.module and option.reset then
				-- kept in another module's settings: that option's own reset (it also tells its own page)
				option.reset()
				ChangedScene(page.pv, scene)
				RefreshPage(page)
			elseif option.key then
				if option.key == "enabled" and SwitchWaits(page, rowTab) then return end -- after combat
				ns.ResetOption(option.module or mod, option.key)
				for _, extra in ipairs(option.with or {}) do if extra.key then ns.ResetOption(mod, extra.key) end end
				ChangedScene(page.pv, scene)
				RefreshPage(page)
			elseif option.reset then -- an option without a key of ours (a game cvar) says itself how to go back
				option.reset()
				-- a set's members that say so too (another module's settings: a Proxy's size, X and Y) go back with it
				for _, extra in ipairs(option.with or {}) do if not extra.key and extra.reset then extra.reset() end end
				ChangedScene(page.pv, scene)
				RefreshPage(page)
			elseif option.keys then -- an option standing for several settings of this page's module: all of them
				for _, key in ipairs(option.keys) do ns.ResetOption(mod, key) end
				ChangedScene(page.pv, scene)
				RefreshPage(page)
			end
		end
		local function Reset() return ns.ByPlayer(ResetNow) end
		region:EnableMouse(true)
		region:SetScript("OnMouseUp", function(_, mouseButton) if mouseButton == "RightButton" then Reset() end end)
		if page.buildScenes then page.buildScenes.regions[#page.buildScenes.regions + 1] = { region = region, scene = scene } end
		region:SetScript("OnEnter", function(self)
			hover:Show()
			if option.tip then
				-- Explanations live in a tooltip on the option, never on the page.
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:AddLine(option.label, 1, 1, 1)
				GameTooltip:AddLine(type(option.tip) == "function" and option.tip() or option.tip, 0.86, 0.87, 0.88, true)
				if option.gameSetting then GameTooltip:AddLine("Blizzard's own setting: the game keeps it.", 0.52, 0.54, 0.57, true) end
				GameTooltip:Show()
			end
		end)
		region:SetScript("OnLeave", function()
			hover:Hide()
			GameTooltip:Hide()
		end)
		if option.key or option.keys then
			local keys = {}
			if option.key then keys[1] = { option.module or mod, option.key } end
			for _, extra in ipairs(option.with or {}) do if extra.key then keys[#keys + 1] = { extra.module or mod, extra.key } end end
			for _, key in ipairs(option.keys or {}) do keys[#keys + 1] = { mod, key } end
			page.dots = page.dots or {}
			page.dots[#page.dots + 1] = { keys = keys, option = option, tab = page.buildTab,
				dot = ChangedDot(region, option, function(of)
					local def = ns.modules[of and of.module or mod] or {}
					return def.defaults and ns.ResetDefaults(def) or {}
				end, Reset) }
		end
		return Reset
	end

	local function Control(region, option, Reset)
		local widget = CONSTRUCTORS[option.type](region, option, function(value)
			if not option.set and option.key == "enabled" and SwitchWaits(page, rowTab) then
				RefreshPage(page) -- refused: the box goes back, its note says "after combat"
				return
			end
			ns.ByPlayer(function() if option.set then option.set(value) else ns.SetOption(option.module or mod, option.key, value) end end)
			ChangedScene(page.pv, SceneOf(section, option))
			RefreshPage(page)
		end, Reset)
		return widget
	end

	-- A control takes the pointer from its row: it keeps the row's highlight (its scene comes from the poller).
	local function HoverWith(widget, option, hover)
		if not widget.HookScript then return end
		widget:HookScript("OnEnter", function() hover:Show() end)
		widget:HookScript("OnLeave", function() hover:Hide() end)
	end

	-- The section's place and rows, for Relayout (rows that come and go: rowShownIf).
	local record = { holder = holder, x = x, top = top, rows = {}, module = mod }
	page.layoutRecord = record
	for rowIndex, row in ipairs(rows) do
		local firstBound = #page.bound + 1
		local rowFrame = CreateFrame("Frame", nil, holder)
		rowFrame:SetSize(width, ROW)
		rowFrame:SetPoint("TOPLEFT", 0, -(SECTION_HEAD + (rowIndex - 1) * ROW))
		local hairline
		if rowIndex > 1 and not row.cont then
			hairline = Style.Solid(rowFrame, "BORDER", "hair")
			hairline:SetPoint("TOPLEFT", 12, 0)
			hairline:SetPoint("TOPRIGHT", 0, 0)
			hairline:SetHeight(1)
		end
		local shownIf = row.items[1] and row.items[1].rowShownIf
		if shownIf then page.flexRows = true end
		record.rows[rowIndex] = { frame = rowFrame, hairline = hairline, shownIf = shownIf, firstBound = firstBound }
		local hover
		if row.cont and row.block and row.block.hover then
			hover = row.block.hover -- one band for the whole block
		else
			hover = Style.Solid(rowFrame, "BACKGROUND", "panelHi", 0.5)
			hover:SetPoint("TOPLEFT")
			hover:SetPoint("TOPRIGHT")
			hover:SetHeight(ROW * (row.block and row.block.lines or 1))
			hover:Hide()
			if row.block then row.block.hover = hover end
		end

		if row.heading then
			-- a sub-heading: the label column's edge, 11 muted, on the row's lower part so it reads with the rows under it
			local heading = Style.Text(rowFrame, 11, "muted")
			heading:SetPoint("BOTTOMLEFT", 12, 6)
			heading:SetText(row.heading)
		end

		if row.checks then
			-- A check in a cell from regionX, regionWidth wide: its box 12 in, its label 8 after the box.
			local function CheckCell(option, regionX, regionWidth)
				local region = CreateFrame("Frame", nil, rowFrame)
				region:SetPoint("TOPLEFT", regionX, 0)
				region:SetSize(regionWidth, ROW)
				local Reset = Hookup(region, option, hover)
				local widget = Control(region, option, Reset)
				widget:SetPoint("LEFT", 12, 0)
				HoverWith(widget, option, hover)
				local label = Style.Text(region, 12, "text")
				local icon = CheckIcon(region, option)
				if icon then
					icon:SetPoint("LEFT", widget, "RIGHT", 8, 0)
					label:SetPoint("LEFT", icon, "RIGHT", 6, 0)
				else
					label:SetPoint("LEFT", widget, "RIGHT", 8, 0)
				end
				label:SetPoint("RIGHT", region, "RIGHT", -6, 0)
				label:SetJustifyH("LEFT")
				label:SetWordWrap(false)
				label:SetText(option.label)
				-- A note column for a check that has one (Performance's "was on", Interface's "Game setting").
				local note
				if option.note or option.key == "enabled" then -- a switch row's "after combat" (RefreshPage)
					note = Style.Text(region, 11, "muted")
					note:SetPoint("RIGHT", region, "RIGHT", -12, 0)
					note:SetJustifyH("RIGHT")
					note:SetWordWrap(false)
					label:SetPoint("RIGHT", note, "LEFT", -8, 0)
				end
				page.bound[#page.bound + 1] = { option = option, widget = widget, label = label, icon = icon, note = note, cell = region, child = childOf[option], headMeta = headMeta }
			end
			if row.lead then
				-- LK: the row label in the label column, the checks on the section's shared slot grid after it.
				local lead = Style.Text(rowFrame, 12, "text")
				lead:SetPoint("LEFT", 12, 0)
				lead:SetText(row.lead)
				local startX = 12 + labelColumn[1] + 12
				if row.sub then
					local sub = Style.Text(rowFrame, 11, "muted")
					sub:SetPoint("RIGHT", rowFrame, "LEFT", startX - 12, 0)
					sub:SetText(row.sub)
				end
				if row.block and not row.cont and #row.block.options > 0 and not row.block.options[1].custom then
					-- the block's label: right-click puts every check of the block back to its default
					local block = row.block
					local head = CreateFrame("Frame", nil, rowFrame)
					head:SetPoint("TOPLEFT", 0, 0)
					head:SetSize(startX - 4, ROW * block.lines)
					head:EnableMouse(true)
					head:SetScript("OnEnter", function(self)
						hover:Show()
						GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
						GameTooltip:AddLine(block.label or "", 1, 1, 1)
						GameTooltip:AddLine("Right-click: every spell of this row back to its default.", 0.86, 0.87, 0.88, true)
						GameTooltip:Show()
					end)
					head:SetScript("OnLeave", function() hover:Hide() GameTooltip:Hide() end)
					head:SetScript("OnMouseUp", function(_, mouseButton)
						if mouseButton ~= "RightButton" then return end
						ns.ByPlayer(function()
						-- quiet resets first (resetSilent: the value only), then the module refreshed once
						local refresh
						for _, option in ipairs(block.options) do
							if option.resetSilent then option.resetSilent() refresh = option.refreshId or mod
							elseif option.reset then option.reset()
							elseif option.key then ns.ResetOption(option.module or mod, option.key) end
						end
						if refresh then ns.RefreshModule(refresh) end
						RefreshPage(page)
						end)
					end)
				end
				local slot = math.min(180, math.floor((width - 12 - startX) / math.max(1, leadSlots)))
				for index, option in ipairs(row.items) do
					local boxX = startX + (index - 1) * slot
					-- the last check may run to the row's end, so a label longer than its slot is not cut
					local regionWidth = index == #row.items and (width - boxX + 12) or slot
					CheckCell(option, boxX - 12, regionWidth)
				end
			elseif row.flow then
				-- A flowing line (a family, or three or four short checks in a half section).
				local boxX = row.flowX or 12
				for index, option in ipairs(row.items) do
					local labelEnd = boxX + 14 + 8 + CheckLabelWidth(option)
					CheckCell(option, boxX - 12, labelEnd + 6 - (boxX - 12))
					boxX = labelEnd + ((index == 1 and row.family) and FLOW_FAMILY_GAP or FLOW_GAP)
				end
			else
				-- Checks in slots: a box, then its label; a long label takes two slots.
				local capacity = row.capacity or (width >= CONTENT - 1 and 4 or 2)
				local slotWidth = width / capacity
				local slot = 0
				if #row.items == 1 and row.items[1].note then
					-- A lone check with a note (one option per row, its note at the row's end): the whole row is its cell.
					capacity, slotWidth = 1, width
				end
				for _, option in ipairs(row.items) do
					local slots = math.min(capacity, CheckNeed(option) > slotWidth and 2 or 1)
					CheckCell(option, slot * slotWidth, slots * slotWidth)
					slot = slot + slots
				end
			end
		else
			for index, option in ipairs(row.items) do
				local half = (row.pair and index == 2) and 2 or 1
				local regionX = half == 2 and (HALF + GUTTER) or 0
				local regionWidth = row.pair and halfWidth or width
				local region = CreateFrame("Frame", nil, rowFrame)
				region:SetPoint("TOPLEFT", regionX, 0)
				region:SetSize(regionWidth, ROW)
				local Reset = Hookup(region, option, hover)

				local indent = childOf[option] and 20 or 0
				local label = Style.Text(region, 12, "text")
				label:SetPoint("LEFT", 12 + indent, 0)
				label:SetJustifyH("LEFT")
				label:SetWordWrap(false)
				label:SetText(option.label)
				local controlX = 12 + labelColumn[half] + 12
				-- A control that cannot fit at the section's column, even at its least width, starts after its own label
				-- (2026-10-12: Navigation's five rare pin styles ran past the row at the column a longer label set).
				if not row.pair and MinRowWidth(option, controlX) > regionWidth then
					controlX = math.min(controlX, 12 + indent + LabelWidth(option.label) + 12)
				end

				local widget = Control(region, option, Reset)
				widget:SetPoint("LEFT", region, "LEFT", controlX, 0)
				HoverWith(widget, option, hover)
				local lastControl = widget
				if type(option.preview) == "function" then
					-- A small speaker next to a sound choice: hear it without leaving the row.
					local speaker = CreateFrame("Button", nil, region)
					speaker:SetSize(18, 18)
					speaker:SetPoint("LEFT", widget, "RIGHT", 8, 0)
					speaker.icon = speaker:CreateTexture(nil, "ARTWORK")
					speaker.icon:SetAllPoints()
					speaker.icon:SetTexture("Interface\\COMMON\\VoiceChat-Speaker")
					speaker.icon:SetVertexColor(Style.Color("muted"))
					speaker:SetScript("OnEnter", function(self) self.icon:SetVertexColor(Style.Color("text")) end)
					speaker:SetScript("OnLeave", function(self) self.icon:SetVertexColor(Style.Color("muted")) end)
					speaker:SetScript("OnClick", function() option.preview() end)
					lastControl = speaker
				end
				local resetButton
				if HasResetButton(option) then
					-- A button row's own Reset (option.reset: Move | Reset of a place, 0.99.115), the row's right-click reset
					-- as a button: 8 after the button, in the row's width sums (ResetRoom) and before the note.
					resetButton = ns.Widgets.Button(region, option.resetText or "Reset", Reset)
					resetButton:SetPoint("LEFT", lastControl, "RIGHT", RESET_GAP, 0)
					HoverWith(resetButton, option, hover)
					lastControl = resetButton
				end
				-- A set drawn on one row (font + size + outline): each further control after an 11 muted inline label.
				local extras, sliders = {}, {}
				local controls = { sliders = sliders, selects = {}, segments = {} }
				local function Collect(kind, control)
					if kind == "slider" then sliders[#sliders + 1] = control
					elseif kind == "select" then controls.selects[#controls.selects + 1] = control
					elseif kind == "choice" then controls.segments[#controls.segments + 1] = control end
				end
				Collect(option.type, widget)
				for _, extra in ipairs(option.with or {}) do
					local inline = Style.Text(region, 11, "muted")
					inline:SetPoint("LEFT", lastControl, "RIGHT", 14, 0)
					inline:SetText(extra.label or "")
					local extraScene = SceneOf(section, extra, option)
					local extraWidget = CONSTRUCTORS[extra.type](region, extra, function(value)
						ns.ByPlayer(function() if extra.set then extra.set(value) else ns.SetOption(mod, extra.key, value) end end)
						ChangedScene(page.pv, extraScene)
						RefreshPage(page)
					end, function()
						if extra.key then
							ns.ByPlayer(ns.ResetOption, mod, extra.key)
							ChangedScene(page.pv, extraScene)
							RefreshPage(page)
						elseif extra.reset then -- a member kept in another module's settings says itself how to go back
							ns.ByPlayer(extra.reset)
							ChangedScene(page.pv, extraScene)
							RefreshPage(page)
						end
					end)
					extraWidget:SetPoint("LEFT", inline, "RIGHT", 6, 0)
					HoverWith(extraWidget, extra.preview and extra or option, hover)
					Collect(extra.type, extraWidget)
					lastControl = extraWidget
					-- source, from, to: the member itself and the part of the row it takes (the search's locator)
					extras[#extras + 1] = { option = setmetatable({ dependsOn = extra.dependsOn or option.dependsOn, dependsOff = (extra.dependsOn and extra or option).dependsOff, enabledIf = extra.enabledIf or option.enabledIf }, { __index = extra }), widget = extraWidget, label = inline, cell = region, child = true, inline = true,
						source = extra, from = inline, to = extraWidget }
				end
				-- Spare width goes to the sliders (longer track, finer control); a lone slider stops at the half's edge
				-- so sliders line up down the page. A row that is too wide for its region gives width back instead. The
				-- note column keeps the room its widest text needs either way.
				local limit = (row.pair or #extras == 0) and math.min(regionWidth, halfWidth) or regionWidth
				local noteRoom = NoteRoom(option, childOf[option])
				local used = controlX + widget:GetWidth()
				if type(option.preview) == "function" then used = used + 26 end
				if resetButton then used = used + RESET_GAP + resetButton:GetWidth() end
				for _, e in ipairs(extras) do used = used + 14 + math.ceil(e.label:GetStringWidth()) + 6 + e.widget:GetWidth() end
				local spare = math.min(limit - 12, regionWidth - 12 - noteRoom) - used
				if spare > 0 and #sliders > 0 then
					for _, s in ipairs(sliders) do if s.SetTrackWidth then s:SetTrackWidth(s:GetWidth() - 46 + spare / #sliders) end end
				elseif used + 12 + noteRoom > regionWidth then
					ShrinkToFit(controls, used + 12 + noteRoom - regionWidth)
				end
				-- A reason for a disabled option, when the cause is not the row it depends on: at the region's end.
				local note = Style.Text(region, 11, "muted")
				note:SetPoint("LEFT", lastControl, "RIGHT", 16, 0)
				note:SetPoint("RIGHT", -12, 0)
				note:SetJustifyH("RIGHT")
				note:SetWordWrap(false)
				-- option.decorate(region, widget, note): a module's own pieces between the control and the note (Action bars >
				-- Macros: the macro's icon and what it uses now), built once with the row.
				if type(option.decorate) == "function" then option.decorate(region, widget, note) end
				page.bound[#page.bound + 1] = { option = option, widget = widget, label = label, note = note, cell = region, child = childOf[option], headMeta = headMeta,
					to = #extras > 0 and widget or nil, reset = resetButton }
				for _, extra in ipairs(extras) do page.bound[#page.bound + 1] = extra end
			end
		end
		-- Where each option sits in its tab's scroll child, for the search's jump.
		for index = firstBound, #page.bound do
			page.bound[index].y = y + top + SECTION_HEAD + (rowIndex - 1) * ROW
			page.bound[index].tab = page.buildTab
			page.bound[index].module = mod
			page.bound[index].classOnly = section.classOnly
		end
		record.rows[rowIndex].lastBound = #page.bound
	end
	return SECTION_HEAD + #rows * ROW + top
end

-- The sections of a group: two short ones, or one marked side = true, share the width.
local function Short(section)
	if #section.options > 3 or section.rows then return false end
	for _, option in ipairs(section.options) do if not IsCheck(option) then return false end end
	return true
end

-- Bands of sections (one, or two side by side) per tab, kept for Relayout. fullWidth: every section takes the whole
-- width (a regrouped tab - Unit frames > Auras by frame - whose sections have no side, width or scene of their own;
-- controller Ruling 21). top: where the first section starts (under a tab's custom area; 0 otherwise).
local function BuildSections(page, parent, sections, fullWidth, top)
	local y, i = top or 0, 1
	local y0 = y -- the first section sits close under the title only with nothing above it
	local bands = {}
	page.layoutBands = page.layoutBands or {}
	page.layoutBands[page.buildTab or 1] = { parent = parent, bands = bands, top = y }
	while i <= #sections do
		local section, nextSection = sections[i], sections[i + 1]
		local sideBySide = not fullWidth and nextSection and (nextSection.side or (Short(section) and Short(nextSection) and #section.options == #nextSection.options))
		-- A section whose controls cannot fit half the page is not put beside another: both take the full width.
		if sideBySide and not (SectionFits(section, HALF) and SectionFits(nextSection, HALF)) then sideBySide = false end
		if sideBySide then
			local left = BuildSection(page, parent, section, 0, y, HALF, i == 1 and y0 == 0)
			local leftRecord = page.layoutRecord
			local right = BuildSection(page, parent, nextSection, HALF + GUTTER, y, HALF, i == 1 and y0 == 0)
			bands[#bands + 1] = { leftRecord, page.layoutRecord }
			y = y + math.max(left, right)
			i = i + 2
		else
			y = y + BuildSection(page, parent, section, 0, y, CONTENT, i == 1 and y0 == 0)
			bands[#bands + 1] = { page.layoutRecord }
			i = i + 1
		end
	end
	return y
end

-- Rows that come and go (rowShownIf, read from the section's module's settings): each section packs its shown rows
-- from the top (the first one without its hairline), shrinks to them, and every band below moves up; the tab's scroll
-- height follows. Only pages that have such a row run this (RefreshPage).
function Relayout(page)
	if not page.flexRows then return end
	for _, tab in pairs(page.layoutBands or {}) do
		local y = tab.top or 0
		for _, band in ipairs(tab.bands) do
			local tallest = 0
			for _, record in ipairs(band) do
				local db = ns.GetDB(record.module) or {}
				local k = 0
				for _, row in ipairs(record.rows) do
					local shown = not row.shownIf or (row.shownIf(db) and true or false)
					row.frame:SetShown(shown)
					if shown then
						row.frame:ClearAllPoints()
						row.frame:SetPoint("TOPLEFT", 0, -(SECTION_HEAD + k * ROW))
						if row.hairline then row.hairline:SetShown(k > 0) end
						for index = row.firstBound, row.lastBound or row.firstBound - 1 do
							if page.bound[index] then page.bound[index].y = y + record.top + SECTION_HEAD + k * ROW end
						end
						k = k + 1
					end
				end
				record.holder:SetHeight(SECTION_HEAD + k * ROW)
				record.holder:ClearAllPoints()
				record.holder:SetPoint("TOPLEFT", record.x, -(y + record.top))
				Motion.Forget(record.holder)
				tallest = math.max(tallest, SECTION_HEAD + k * ROW + record.top)
			end
			y = y + tallest
		end
		tab.parent:SetHeight(y + 16 + 40) -- as BuildPage sizes it
	end
end

local building -- the frame of the page being built: hidden if the build fails halfway (0.14.21: a half-built
                -- preview strip stayed on screen over every other page)

-- The modules a page shows: each tab's source, its sections' modules, and the modules its rows keep a value in
-- (option.module). Panel.RefreshPage / RebuildPage / Reveal / OpenOverlay given a module id act on a page that has it.
local function HostsSet(tabs)
	local hosts = {}
	for _, tab in ipairs(tabs) do
		if tab.src then hosts[tab.src] = true end
		for _, id in ipairs(tab.modules or {}) do hosts[id] = true end
		for _, section in ipairs(tab.sections or {}) do
			for _, option in ipairs(section.options or {}) do
				if option.module then hosts[option.module] = true end
			end
		end
	end
	return hosts
end

--------------------------------------------------------------------------------
-- Preview strips and overlays, one per module (see the header): a page and tab showing the module borrows them.
--------------------------------------------------------------------------------

-- A strip made from a preview spec, kept in store[id] (previews: a module's; pagePreviews: a page's shared one). title:
-- what a failed build names.
local function NewStrip(store, id, spec, title)
	local pv = { id = id, spec = spec, height = spec.height or PREVIEW } -- a module may ask for a taller strip
	pv.frame = CreateFrame("Frame", nil, window.content)
	pv.frame:SetSize(CONTENT, pv.height)
	if spec.clips then pv.frame:SetClipsChildren(true) end
	pv.frame:Hide()
	local bg = pv.frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.169, 0.204, 0.180, 1) -- a stand-in for the game world
	-- Test mode's mark (spec 4c, controller Ruling 13; the model's .ptest): "Test mode" in 11 info on a 0.16 info tint,
	-- 14 high, 6 either side, at 8, 6 from the strip's top left, over whatever the strip draws.
	local mark = CreateFrame("Frame", nil, pv.frame)
	mark:SetPoint("TOPLEFT", pv.frame, "TOPLEFT", 8, -6)
	local tint = mark:CreateTexture(nil, "BACKGROUND")
	tint:SetAllPoints()
	local ir, ig, ib = Style.Color("info")
	tint:SetColorTexture(ir, ig, ib, 0.16)
	mark.text = Style.Text(mark, 11, "info")
	mark.text:SetPoint("LEFT", 6, 0)
	mark.text:SetText("Test mode")
	mark:SetSize(math.ceil(mark.text:GetStringWidth()) + 12, 14)
	mark:Hide()
	pv.mark = mark
	store[id] = pv -- kept before its Build: a strip that fails is not built again on every open
	if spec.scenes then
		-- Scenes: each one a frame of its own over the strip, the default built now (see "Preview scenes").
		pv.sceneFrames, pv.sceneLive = {}, {}
		pv.baseDefault = spec.default or "default"
		pv.sceneDefault = pv.baseDefault
		SceneFrame(pv, pv.sceneDefault)
	else
		pv.stage = Fit.NewStage(pv) -- the strip's own picture, moved by the fit (see "Preview fit")
		local ok, err = pcall(spec.Build, pv.stage)
		if not ok then
			ns.HandleError(err)
			ns.Print(("the preview of '%s' could not be built: %s"):format(tostring(title), tostring(err)))
		end
	end
	return pv
end

local function PreviewOf(id)
	local pv = previews[id]
	if pv then return pv end
	local def = ns.modules[id]
	local spec = def and def.page and def.page.preview
	if not spec then return nil end
	return NewStrip(previews, id, spec, ns.Features.TitleOf(id))
end

-- A page's shared preview (Menu page `preview`: Enemy plates' "enemyPlate", Modules/Nameplates/EnemyPreview.lua): one
-- strip above the tab row, the same on every tab; its spec is ns.PagePreviews[name], in a module's preview's shape.
local function PagePreviewOf(page)
	local name = page.menu and page.menu.preview
	if not name then return nil end
	local pv = pagePreviews[name]
	if pv then return pv end
	local spec = ns.PagePreviews and ns.PagePreviews[name]
	if not spec then return nil end
	return NewStrip(pagePreviews, name, spec, page.menu.title)
end

-- The room the open tab's preview takes above the bands (its height and 12), from the module's spec. A testOnly strip
-- (Test mode) takes it only while drawn, and part of it while it unfolds or folds (pv.unfold, 0..1).
-- A tab of the menu marked noPreview shows no strip of its source module (For me: the Character panel module's strip
-- is the Character panel page's picture, not For me's).
local function NoPreview(page)
	local raw = page.menu and page.menu.tabs and page.menu.tabs[page.tab or 1]
	return raw ~= nil and raw.noPreview == true
end

local function PreviewRoom(page)
	if page.menu and page.menu.preview then return 0 end -- the page's shared strip is above the tab row (BuildPage)
	if NoPreview(page) then return 0 end
	local src = TabSrc(page)
	local def = ns.modules[src]
	local spec = def and def.page and def.page.preview
	if not spec then return 0 end
	local full = (spec.height or PREVIEW) + 12
	if spec.testOnly then
		local pv = previews[src]
		if pv and page.pv == pv and pv.unfold then return full * pv.unfold end
		return StripActive(page, spec) and full or 0
	end
	return full
end

-- The strip's own start and stop (its scenes, or its OnShow / OnHide), once each way: pv.live.
local function StartStrip(page, pv)
	if pv.live then return end
	pv.live = true
	if pv.sceneFrames then
		ResetScenes(pv, true) -- opens on the default scene, at once
		PollScenes(page)
	elseif pv.spec.OnShow then
		pv.spec.OnShow()
	end
	Fit.Showing(pv.stage)
	Fit.All(pv, true)
	Fit.Watch()
end

local function StopStrip(pv)
	if not pv.live then return end
	pv.live = false
	if pv.sceneFrames then
		ResetScenes(pv) -- every scene that runs something is stopped, the default's included
	elseif pv.spec.OnHide then
		pv.spec.OnHide()
	end
end

-- A testOnly strip's height and fade at p (0 folded, 1 drawn), and the bands and sections under it.
local function UnfoldAt(page, pv, p)
	pv.unfold = p
	pv.frame:SetHeight(math.max(0.001, pv.height * p))
	pv.frame:SetAlpha((pv.frame.dimTo or 1) * p)
	if page.PlaceBands then page.PlaceBands() end
end

-- The open tab's preview put in its place: under the tab row (or the title on a page of one tab), on the tab's own
-- scene (tab.scene: the Threat page's Orb tab opens the unit frames' strip on its orb) - on its test scene while the
-- tab's stand-ins run (scenes.test). A testOnly strip is there only while they run, drawn at once (the page opens calm).
-- A page with a shared preview (Menu page `preview`) shows that strip on every tab, above the tab row (page.previewTop),
-- and none of its tabs' module strips.
local function AttachPreview(page)
	if page.static then return end
	local tab = page.tabs[page.tab]
	local shared = page.menu and page.menu.preview ~= nil
	local pv
	if shared then pv = PagePreviewOf(page) elseif not NoPreview(page) then pv = tab and PreviewOf(tab.src) end
	page.pv, page.preview = pv, pv and pv.frame
	page.previewHeight = pv and pv.height
	if not pv then return end
	local active = TestActive(page)
	pv.frame:SetParent(page.frame)
	pv.frame:ClearAllPoints()
	pv.restY = -(shared and page.previewTop or page.bodyTop)
	pv.frame:SetPoint("TOPLEFT", page.frame, "TOPLEFT", 0, pv.restY)
	pv.frame:SetSize(CONTENT, pv.height)
	Motion.Stop(pv.frame, "unfold")
	if pv.spec.testOnly then
		pv.frame:SetClipsChildren(true) -- it unfolds out of its place, as a band does
		local drawn = StripActive(page, pv.spec)
		pv.unfoldTo = drawn and 1 or 0
		UnfoldAt(page, pv, pv.unfoldTo)
		pv.frame:SetShown(drawn)
	else
		pv.unfold, pv.unfoldTo = nil, nil
		pv.frame:SetAlpha(pv.frame.dimTo or 1)
		pv.frame:Show()
	end
	pv.mark:SetFrameLevel(pv.frame:GetFrameLevel() + 30)
	pv.mark:SetShown(Panel.TestMark(pv, page))
	if pv.sceneFrames then
		pv.tabDefault = (not shared and tab.scene and SceneSpec(pv, tab.scene) and tab.scene) or pv.baseDefault
		-- the scene the tab's stand-ins hold: "test" when the strip has one; a test may hold another (Panel.HoldScene)
		pv.testScene = SceneSpec(pv, "test") and "test" or nil
		pv.testLocked = active and pv.testScene ~= nil
		pv.sceneDefault = pv.testLocked and pv.testScene or pv.tabDefault
	end
	if page.PlaceBands then page.PlaceBands() end
end

local function StartPreview(page)
	local pv = page.pv
	if not (pv and pv.frame:IsShown()) then -- none, or a testOnly strip not drawn now
		scenePoller:Hide()
		return
	end
	StartStrip(page, pv)
end

-- The strip leaves with its tab or page: stopped, and hidden (it is parented to the page, which stays shown on a tab
-- change: Threat's 200-high Orb strip over the Meter tab's rows, review of Task 5). A dim or an unfold on its way ends
-- at its target.
local function StopPreview(page)
	local pv = page.pv
	if not pv then return end
	StopStrip(pv)
	Motion.Stop(pv.frame, "dim")
	Motion.Stop(pv.frame, "unfold")
	if pv.frame.dimTo then pv.frame:SetAlpha(pv.frame.dimTo) end
	pv.frame:Hide()
end

-- The strip held on its test scene (pv.testScene: scenes.test, or one Panel.HoldScene was asked for) or let go back to
-- the tab's default.
local function LockTest(pv, want, animate)
	local default = want and pv.testScene or pv.tabDefault
	if (pv.testLocked or false) == want and pv.sceneDefault == default then return end
	pv.testLocked = want
	pv.sceneDefault = default
	pv.sceneToken = (pv.sceneToken or 0) + 1 -- a hover or return on its way is dropped
	pv.sceneHovered = false
	if pv.live then SwitchScene(pv, nil, not animate) end
end

-- Test mode on the open tab's strip, as the state or a fight changes it under the page (animate: it changed under a
-- visible page): the mark while the state is on; its test scene held while the stand-ins run, else the tab's own
-- default back; a testOnly strip unfolding (height 0 -> its own and a fade, 240 ms ease-out, its OnShow first) or
-- folding (180 ms ease-in, then stopped and hidden).
-- Test mode's mark on the strip: not on a testOnly strip, which shows only in Test mode under the band that says so -
-- the mark sat over its first line ("Sells" on Vendors and mail, the user's screenshot 2026-10-21).
function Panel.TestMark(pv, page)
	return testEnabled and TestEntry(page) ~= nil and not pv.spec.testOnly
end

local function PreviewTest(page, animate)
	local pv = page and page.pv
	if not pv or page.overlayShown or page.static then return end
	local active = TestActive(page)
	local marked = pv.mark:IsShown()
	pv.mark:SetShown(Panel.TestMark(pv, page))
	if pv.sceneFrames then LockTest(pv, active and pv.testScene ~= nil, animate) end
	-- the stand-ins start or stop (what the picture holds changes) and the mark comes or goes: fitted fresh shortly
	if pv.live and (marked ~= pv.mark:IsShown() or pv.fitActive ~= active) then Fit.Soon(pv) end
	pv.fitActive = active
	if not pv.spec.testOnly then return end
	active = StripActive(page, pv.spec)
	local to = active and 1 or 0
	if pv.unfoldTo == to then return end
	pv.unfoldTo = to
	Motion.Stop(pv.frame, "unfold")
	if active then
		pv.frame:Show()
		StartStrip(page, pv)
	end
	local function Done()
		UnfoldAt(page, pv, to)
		if not active then
			StopStrip(pv)
			pv.frame:Hide()
			if page == current then scenePoller:Hide() end
		end
	end
	if not animate then Done() return end
	local from = pv.unfold or 0
	Motion.Run(pv.frame, "unfold", active and 0.24 or 0.18, 0, function(p) UnfoldAt(page, pv, from + (to - from) * p) end, Done,
		active and Motion.EaseOut or EaseIn)
end

-- A module's overlay frame, built once. A module's own page code runs guarded: if it fails, the failure is written
-- on the page and nothing else in the window is affected.
-- embedded: the overlay is drawn under a page's shared preview and tab row (Build gets { embedded = true }; the first
-- page to show it decides, and only Enemy plates shows the cast bar's chooser).
local function OverlayOf(id, embedded)
	local state = overlays[id]
	if state then return state end
	local overlay = ns.modules[id].page.overlay
	state = { id = id, frame = CreateFrame("Frame", nil, window.content) }
	state.frame:SetAllPoints()
	state.frame:Hide()
	overlays[id] = state
	local ok, err = pcall(overlay.Build, state.frame, { embedded = embedded and true or false })
	if not ok then
		ns.HandleError(err)
		state.broken = true
		local text = Style.Text(state.frame, 12, "muted")
		text:SetPoint("TOPLEFT", 0, -30)
		text:SetWidth(CONTENT)
		text:SetJustifyH("LEFT")
		text:SetText(("This page could not be built. The rest of SpookieUI is unaffected.\n\n%s"):format(tostring(err)))
	end
	return state
end

-- A module's custom area (a guide's page drawn by its overlay's Build into a tab, Task 6): one frame per module, made
-- once; the page that shows it parents it into the tab's scroll child (BuildPage). Its Build runs on first show.
local function CustomOf(id)
	local state = customs[id]
	if state then return state end
	local def = ns.modules[id]
	if not (def and def.page and def.page.overlay) then return nil end
	state = { id = id, frame = CreateFrame("Frame", nil, window.content) }
	state.frame:Hide()
	customs[id] = state
	return state
end

-- The open tab's custom area comes with the tab: built the first time (embedded: no title of its own, its "?" after the
-- page's title), then its OnShow. Another class's module builds nothing: the area says who it is for. A module's own
-- page code runs guarded: a failure is written in the area, the rest of the window goes on.
local function StartCustom(page)
	local tab = page.tabs[page.tab or 1]
	local id = tab and tab.custom
	local state = id and customs[id]
	if not state then return end
	local def = ns.modules[id]
	local overlay = def.page.overlay
	if ns.WrongClass(def) then
		if not state.note then
			state.note = Style.Text(state.frame, 12, "muted")
			state.note:SetPoint("TOPLEFT", 0, -4)
			state.note:SetText(ForClassText(def.classOnly) .. ". Nothing here runs for this character.")
		end
		return
	end
	if not state.built then
		state.built = true
		local ok, err = pcall(overlay.Build, state.frame, { embedded = true, titleAnchor = page.titleText })
		if not ok then
			ns.HandleError(err)
			state.broken = true
			local text = Style.Text(state.frame, 12, "muted")
			text:SetPoint("TOPLEFT", 0, -4)
			text:SetWidth(CONTENT)
			text:SetJustifyH("LEFT")
			text:SetText(("This guide could not be built. The rest of SpookieUI is unaffected.\n\n%s"):format(tostring(err)))
		end
	end
	if state.broken then return end
	-- Its "?" after this page's title (a page built again has a new title row).
	local help = state.frame.help
	if help then
		help:SetParent(page.frame)
		help:ClearAllPoints()
		help:SetPoint("LEFT", page.titleText, "RIGHT", 12, 0)
		help:Show()
	end
	page.customShown = id
	if overlay.OnShow then
		local ok, err = pcall(overlay.OnShow)
		if not ok then
			ns.HandleError(err)
			if not state.showFailed then
				state.showFailed = true
				ns.Print(("page '%s' failed to open (shown once): %s"):format(tostring(ns.Features.TitleOf(id)), tostring(err)))
			end
		end
	end
end

local function StopCustom(page)
	local id = page.customShown
	if not id then return end
	page.customShown = nil
	local overlay = ns.modules[id].page.overlay
	if overlay.OnHide then
		local ok, err = pcall(overlay.OnHide)
		if not ok then ns.HandleError(err) end
	end
	local help = customs[id] and customs[id].frame.help
	if help then help:Hide() end
end

-- The overlay the open tab opens on: its source module's, while that module's ShouldShow says so (the cast bar's
-- style chooser before a style is chosen; the overview, Profiles and What's new always). A custom tab's module draws its
-- area instead (Task 6: the guides are no cover any more).
local function OverlayToShow(page)
	if page.static then return nil end
	local tab = page.tabs and page.tabs[page.tab or 1]
	if tab and tab.custom and tab.custom == tab.src then return nil end
	local src = TabSrc(page)
	local def = src and ns.modules[src]
	local overlay = def and def.page and def.page.overlay
	if overlay and overlay.ShouldShow(ns.GetDB(src)) then return src end
	return nil
end

--------------------------------------------------------------------------------
-- Host pages
--------------------------------------------------------------------------------

local SwitchTab -- defined after ShowPage

-- A tab's Reset (spec 4e): a tab that shows a whole module (every section of its source, no section of another module,
-- no other page showing the module) resets the module, and the rows it shows from another module's settings
-- (option.module: Route's route line) too; any other tab resets the keys of its own sections only (Arrow's Reset
-- leaves the Map tab's settings of the same module alone).
local function ResetTab(page, index)
	local tab, raw = page.tabs[index], page.menu.tabs[index] or {}
	local src = tab.src
	-- In combat, when a module under the tab waits for the end of combat (action buttons, secure frames, macros), the
	-- whole Reset waits: its button is faint and its tooltip says so (final review 2026-10-19: skipping only the switch
	-- rows still wrote Smart macros' potion, food, ... rows, which write macros).
	if SwitchWaits(page, index) then
		RefreshPage(page)
		return false
	end
	local whole = raw.secs == "*" and #tab.modules == 1 and tab.modules[1] == src and #Tree.HostsOf(src) == 1
	if whole then
		ns.ResetModule(src)
		for _, section in ipairs(tab.sections) do
			for _, option in ipairs(section.options) do
				if option.key and option.module and option.module ~= src then
					if option.reset then option.reset() else ns.ResetOption(option.module, option.key) end
				end
			end
		end
	else
		for _, meta in ipairs(page.sectionMeta) do
			if meta.tab == index then
				for _, ref in ipairs(meta.keys) do ns.ResetOption(ref[1], ref[2]) end
			end
		end
		-- an option kept in another module's settings tells its own page too (its reset), as a section's Reset does
		for _, section in ipairs(tab.sections) do
			for _, option in ipairs(section.options) do
				if option.module and option.reset then option.reset() end
			end
		end
		-- Ruling 10 (final review 2026-10-19): what the menu remembered of the tab's modules goes, as a whole module's
		-- Reset does (ns.ResetModule): an On after the Reset never brings back values from before it.
		for _, id in ipairs(tab.modules) do Tree.ForgetModule(id) end
	end
	RefreshPage(page)
	return true
end

-- Why a switch is dead, in its tooltip.
local WHY = {
	combat = "Waits for the end of combat",
	class = "Another class's: it never runs for this character",
	none = "Nothing here has a switch of its own",
}

-- A switch's tooltip: what it switches, the schema's own words for that switch (the "enabled" option's tip), its
-- state, why it is dead.
local function SwitchTip(switch, name, tip)
	GameTooltip:SetOwner(switch, "ANCHOR_BOTTOM")
	GameTooltip:AddLine(name or "", 1, 1, 1)
	if tip then GameTooltip:AddLine(type(tip) == "function" and tip() or tip, 0.86, 0.87, 0.88, true) end
	GameTooltip:AddLine(switch.value and "On. Off: nothing of it runs; your settings are kept." or "Off: nothing of it runs. Click to turn it on.", 0.86, 0.87, 0.88, true)
	if switch.why then GameTooltip:AddLine(WHY[switch.why] or tostring(switch.why), 0.52, 0.54, 0.57, true) end
	GameTooltip:Show()
end

-- The tip of a module's own "enabled" option (left out of the sections: the switch stands for it).
local function EnabledTip(id)
	local def = ns.modules[id]
	local spec = def and def.page
	if not spec then return nil end
	for _, group in ipairs(spec.tabs or { { sections = spec.sections or {} } }) do
		for _, section in ipairs(group.sections or {}) do
			for _, option in ipairs(section.options or {}) do
				if option.key == "enabled" and option.tip then return option.tip end
			end
		end
	end
end

-- The tab's title buttons, right to left: Reset, the source module's titleButton, its titleButtons (Swing timer's
-- Move / Lock); only the open tab's show. A tab with noButtons (the Orb tab, Library Books) has Reset alone.
local function BuildTitleButtons(page, index)
	local tab, info = page.tabs[index], page.menu
	local src = tab.src
	local def = ns.modules[src]
	local spec = def and def.page or {}
	local raw = info.tabs[index] or {}
	local list, anchor = {}, nil
	local function Place(button)
		if anchor then button:SetPoint("RIGHT", anchor, "LEFT", -10, 0) else button:SetPoint("TOPRIGHT", page.frame, "TOPRIGHT", 0, 2) end
		anchor = button
		list[#list + 1] = button
		button:Hide()
	end
	if not spec.noReset then
		-- One word, in the title row; the tooltip says what it does.
		local reset = Widgets.Button(page.frame, "Reset", function() ns.ByPlayer(ResetTab, page, index) end)
		reset:SetSize(54, 22)
		Place(reset)
		page.resetButtons[index] = reset -- the harness clicks it (docs/harness/routepage.lua, menupages.lua)
		reset:HookScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine("Back to the defaults for " .. (tab.title or info.title), 0.86, 0.87, 0.88)
			if self.waits then GameTooltip:AddLine(WHY.combat, 0.52, 0.54, 0.57) end
			GameTooltip:AddLine("Right-click a row for that option alone", 0.55, 0.57, 0.6)
			GameTooltip:Show()
		end)
		reset:HookScript("OnLeave", function() GameTooltip:Hide() end)
	end
	-- Test mode, right before Reset, on a tab with stand-ins (spec 4c): one state for the window; the tooltip says what
	-- this tab's stand-ins show (the model's words).
	if Tree.TestOf(page.id, index) then
		local test = Widgets.TestModeButton(page.frame, function() Panel.SetTestMode(not testEnabled) end)
		Place(test)
		page.testButtons[index] = test
		test:HookScript("OnEnter", function(self)
			local entry = Tree.TestOf(page.id, index)
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine("Test mode", 1, 1, 1)
			if entry then
				local text = entry.text:gsub("^%l", string.upper)
				GameTooltip:AddLine(testEnabled and ("On: " .. entry.text .. ". Click again to stop.") or (text .. "."), 0.86, 0.87, 0.88, true)
			end
			GameTooltip:AddLine("One Test mode for the whole window: every page shows its own stand-ins.", 0.52, 0.54, 0.57, true)
			GameTooltip:Show()
		end)
		test:HookScript("OnLeave", function() GameTooltip:Hide() end)
	end
	if not raw.noButtons then
		local titleButton = spec.titleButton
		if titleButton then
			local button = Widgets.Button(page.frame, titleButton.label, titleButton.onClick)
			Place(button)
			page.plainButtons[#page.plainButtons + 1] = button -- dead with its guide (RefreshPage)
		end
		-- Buttons with a state (Swing timer: Move / Lock): the label may change, and one that is on reads in accent.
		for i = #(spec.titleButtons or {}), 1, -1 do
			local buttonSpec = spec.titleButtons[i]
			local function Label() return type(buttonSpec.label) == "function" and buttonSpec.label() or buttonSpec.label end
			-- A page's own Move / Lock (moveMode): unchanged; with Shift it opens the one move mode with this module's
			-- element chosen (UI/MoveMode.lua; user decision 2026-10-07: both ways stay).
			local function SharedMove()
				return buttonSpec.moveMode and IsShiftKeyDown() and ns.MoveMode and ns.MoveMode.ForModule(src) ~= nil
			end
			local button = Widgets.Button(page.frame, Label(), function()
				if SharedMove() then
					if not InCombatLockdown() then ns.MoveMode.EnterFor(src) end
					return
				end
				buttonSpec.onClick()
				RefreshPage(page)
			end)
			function button:Paint()
				local active = buttonSpec.get and buttonSpec.get()
				self.text:SetText(Label())
				self:SetWidth(math.ceil(self.text:GetStringWidth()) + 24)
				self.text:SetTextColor(Style.Color(active and "accent" or (self.hovered and "text" or "muted")))
				local enabled = not page.buttonsDead
				if enabled and buttonSpec.enabledIf then enabled = buttonSpec.enabledIf(ns.GetDB(src)) and true or false end
				self:SetAlpha(enabled and 1 or 0.35)
				self:EnableMouse(enabled)
			end
			button:SetScript("OnEnter", function(self)
				self.hovered = true
				self:Paint()
				if buttonSpec.tip then
					GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
					GameTooltip:AddLine(buttonSpec.tip, 0.86, 0.87, 0.88, true)
					if buttonSpec.moveMode and ns.MoveMode and ns.MoveMode.ForModule(src) then
						GameTooltip:AddLine("Shift-click: move every SpookieUI element together", 0.52, 0.54, 0.57, true)
					end
					GameTooltip:Show()
				end
			end)
			button:SetScript("OnLeave", function(self)
				self.hovered = false
				self:Paint()
				GameTooltip:Hide()
			end)
			Place(button)
			page.titleButtons[#page.titleButtons + 1] = button
		end
	end
	page.tabTitleButtons[index] = list
end

-- A page drawn whole (spec 4b, 4e): the title row (the page switch at x 0 and the title at x 46, or the title alone),
-- the tab row with the open tab's switch, then per tab its preview, its bands and its sections under a scroll, and the
-- footer. Every tab's sections are built now (each in its own scroll child); the preview is the module's (PreviewOf).
local function BuildPage(key)
	local info, tabs = Tree.Page(key), Tree.Compose(key)
	local page = { id = key, menu = info, tabs = tabs, bound = {}, risers = {}, dots = {}, sectionMeta = {}, layoutBands = {},
		children = {}, scenesOf = {}, titleButtons = {}, tabTitleButtons = {}, resetButtons = {}, testButtons = {}, footers = {},
		bandList = { requires = {}, notice = {} }, tab = 1, plainButtons = {}, customFrames = {}, fills = {} }
	page.hosts = HostsSet(tabs)
	page.firstModule = tabs[1] and tabs[1].src
	page.def = ns.modules[page.firstModule] or { page = {} }

	page.frame = CreateFrame("Frame", nil, window.content)
	page.frame:SetAllPoints()
	building = page.frame

	-- The title row. The switch: a category page with several tabs switches every tab at once (spec 4e, "Enemy plates
	-- is off"); with one tab, that tab; a guide, the guide. SpookieUI's pages and the overview have none.
	local multi = #tabs > 1
	if info.kind == "category" then
		page.switchKind = multi and "page" or (tabs[1] and tabs[1].switch and "tab") or nil
	elseif info.kind == "guide" then
		page.switchKind = "guide"
	end
	local title = Style.Text(page.frame, 18, "text")
	title:SetPoint("TOPLEFT", page.switchKind and 46 or 0, 0)
	title:SetText(info.title)
	page.titleText = title
	if page.switchKind then
		local switch = Widgets.Switch(page.frame, { onChange = function(value)
			local ok
			if page.switchKind == "page" then ok = ns.ByPlayer(Tree.SetPage, key, value)
			elseif page.switchKind == "tab" then ok = ns.ByPlayer(Tree.SetTab, key, 1, value)
			else ok = ns.ByPlayer(Tree.SetGuide, key, value) end
			-- done: Menu's switches repaint the window (Panel.RefreshAll); refused (combat): the switch goes back
			if not ok then RefreshPage(page) end
		end })
		switch:SetPoint("TOPLEFT", page.frame, "TOPLEFT", 0, -4)
		local tip = page.switchKind == "tab" and EnabledTip(tabs[1].src) or nil
		switch:HookScript("OnEnter", function(self) SwitchTip(self, info.title, tip) end)
		switch:HookScript("OnLeave", function() GameTooltip:Hide() end)
		page.pageSwitch = switch
		-- The switch with the title, as one cell the options search can mark.
		page.switchCell = CreateFrame("Frame", nil, page.frame)
		page.switchCell:SetPoint("TOPLEFT", switch, "TOPLEFT", -8, 6)
		page.switchCell:SetPoint("BOTTOMRIGHT", title, "BOTTOMRIGHT", 8, -6)
	end
	for index in ipairs(tabs) do BuildTitleButtons(page, index) end
	-- The page's own button (Menu page `button`: Library Books' "Open Library Books"), left of the open tab's buttons
	-- (SetTab places it): a default button, its tip in the tooltip.
	if info.button then
		local spec = info.button
		local button = Widgets.DefaultButton(page.frame, spec.label, function() spec.onClick() end)
		button:HookScript("OnEnter", function(self)
			if not spec.tip then return end
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:AddLine(spec.tip, 0.86, 0.87, 0.88, true)
			GameTooltip:Show()
		end)
		button:HookScript("OnLeave", function() GameTooltip:Hide() end)
		page.dataButton = button
		page.plainButtons[#page.plainButtons + 1] = button
	end

	-- The tab row, under the title: on a page of several tabs (or forceTabs, Classic skins); the open tab's own small
	-- switch at its right end after the tab's name in 11 muted (a category page of several tabs).
	local top = 30
	-- A page's shared preview (Menu page `preview`, Task 8: Enemy plates): drawn once, under the title and above the
	-- tab row, for every tab (AttachPreview places it at page.previewTop); 12 under it, as under a tab's strip.
	if info.preview then
		local pv = PagePreviewOf(page)
		page.previewTop = top
		page.pagePreview = pv and pv.frame
		local spec = ns.PagePreviews and ns.PagePreviews[info.preview]
		top = top + (spec and spec.height or PREVIEW) + 12
	end
	if multi or info.forceTabs then
		local tabRow = CreateFrame("Frame", nil, page.frame)
		tabRow:SetPoint("TOPLEFT", 0, -top)
		tabRow:SetSize(CONTENT, 26)
		local line = Style.Solid(tabRow, "BORDER", "line")
		line:SetPoint("BOTTOMLEFT")
		line:SetPoint("BOTTOMRIGHT")
		line:SetHeight(1)
		page.risers[#page.risers + 1] = tabRow
		page.tabRow = tabRow
		page.tabRowButtons = {}
		local x = 0
		for index, tab in ipairs(tabs) do
			local button = CreateFrame("Button", nil, tabRow)
			button.text = Style.Text(button, 13, "muted")
			button.text:SetPoint("LEFT", 0, 1)
			button.text:SetText(tab.title or info.title)
			button:SetSize(math.ceil(button.text:GetStringWidth()), 26)
			button:SetPoint("TOPLEFT", x, 0)
			button.marker = Style.Solid(button, "ARTWORK", "accent") -- the open tab's underline
			button.marker:SetPoint("BOTTOMLEFT")
			button.marker:SetPoint("BOTTOMRIGHT")
			button.marker:SetHeight(2)
			button.marker:Hide()
			button.colorKey = "muted"
			button:SetScript("OnClick", function() SwitchTab(page, index) end)
			button:SetScript("OnEnter", function(self) if not self.marker:IsShown() then self.text:SetTextColor(Style.Color("text")) end end)
			button:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color(self.colorKey or "muted")) end)
			page.tabRowButtons[index] = button
			x = x + button:GetWidth() + 22
		end
		if multi and info.kind == "category" then
			local switch = Widgets.Switch(tabRow, { small = true, onChange = function(value)
				local ok = ns.ByPlayer(Tree.SetTab, key, page.tab, value)
				if not ok then RefreshPage(page) end
			end })
			switch:SetPoint("RIGHT", tabRow, "RIGHT", 0, 1)
			local name = Style.Text(tabRow, 11, "muted")
			name:SetPoint("RIGHT", switch, "LEFT", -8, 0)
			switch:HookScript("OnEnter", function(self)
				local tab = page.tabs[page.tab]
				SwitchTip(self, tab.title, tab.switch and tab.switch.module and EnabledTip(tab.switch.module) or nil)
			end)
			switch:HookScript("OnLeave", function() GameTooltip:Hide() end)
			page.tabSwitch, page.tabSwitchName = switch, name
			page.tabSwitchCell = CreateFrame("Frame", nil, tabRow)
			page.tabSwitchCell:SetPoint("TOPLEFT", name, "TOPLEFT", -8, 6)
			page.tabSwitchCell:SetPoint("BOTTOMRIGHT", switch, "BOTTOMRIGHT", 4, -4)
		end
		top = top + 26 + 12
	end
	page.bodyTop = top -- the open tab's preview starts here, its bands after it (SetTab)
	-- A page with a shared preview shows a tab's overlay in the content area only (EnterPage): a scroll frame of its
	-- own, from here to the footer.
	if info.preview then
		local host = CreateFrame("ScrollFrame", nil, page.frame)
		host:SetPoint("TOPLEFT", 0, -top)
		host:SetPoint("BOTTOMRIGHT", 0, FOOTER)
		host:EnableMouseWheel(true)
		host:SetScript("OnMouseWheel", function(self, delta)
			local range = self:GetVerticalScrollRange()
			self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * ROW * 2)))
		end)
		host:Hide()
		page.overlayHost = host
	end

	-- Bands (off, needs X, conflict) sit above the sections, where they are seen: not at the page's end. The area
	-- clips them, so the Off band unfolds out of its place (FoldBand).
	local bandArea = CreateFrame("Frame", nil, page.frame)
	bandArea:SetSize(CONTENT, 1)
	bandArea:SetClipsChildren(true)
	page.bandArea = bandArea
	local offBand = Widgets.Band(bandArea, CONTENT)
	offBand.inline = true -- one line, 28 high: its place is 34 with the gap (spec 5)
	offBand:Hide()
	-- Test mode's band (spec 4c): under the Off band, one line in info, while the state is on (PaintTest).
	local testBand = Widgets.Band(bandArea, CONTENT)
	testBand.inline = true
	testBand:Hide()
	page.bands = { off = offBand, test = testBand }
	BandOf(page, "requires", 1)
	BandOf(page, "notice", 1)
	function page.LayoutBands()
		local y = 0
		local order = { page.bands.off, page.bands.test }
		for _, band in ipairs(page.bandList.requires) do order[#order + 1] = band end
		for _, band in ipairs(page.bandList.notice) do order[#order + 1] = band end
		for _, band in ipairs(order) do
			band:ClearAllPoints()
			if band:IsShown() then
				band:SetPoint("TOPLEFT", 0, -y)
				y = y + (band.slot or (band:GetHeight() + BAND_GAP))
			end
		end
		bandArea:SetHeight(math.max(0.001, y))
	end
	-- The bands (and the sections under them) start under the open tab's preview: its room, which a testOnly strip
	-- gives and takes as it unfolds and folds.
	function page.PlaceBands()
		bandArea:ClearAllPoints()
		bandArea:SetPoint("TOPLEFT", 0, -(page.bodyTop + PreviewRoom(page)))
	end

	-- Sections scroll under the fixed title, tabs, preview and bands.
	local scroll = CreateFrame("ScrollFrame", nil, page.frame)
	page.scrollFrame = scroll -- the scene poller counts a row only where it is not scrolled out of sight
	scroll:SetPoint("TOPLEFT", bandArea, "BOTTOMLEFT", 0, 0)
	scroll:SetPoint("BOTTOMRIGHT", 0, FOOTER)
	scroll:EnableMouseWheel(true)

	-- Footer: the tab's two most useful hints, where lead prose used to be.
	local footer = CreateFrame("Frame", nil, page.frame)
	footer:SetPoint("BOTTOMLEFT")
	footer:SetPoint("BOTTOMRIGHT")
	footer:SetHeight(FOOTER)
	local footerLine = Style.Solid(footer, "BORDER", "line")
	footerLine:SetPoint("TOPLEFT")
	footerLine:SetPoint("TOPRIGHT")
	footerLine:SetHeight(1)
	local footerText = Style.Text(footer, 11, "muted")
	footerText:SetPoint("LEFT", 0, -1)
	footerText:SetPoint("RIGHT", 0, -1)
	footerText:SetJustifyH("LEFT")
	footerText:SetWordWrap(false)
	page.footerText = footerText

	for index, tab in ipairs(tabs) do
		local def = ns.modules[tab.src]
		local spec = def and def.page or {}
		-- A section whose rows come from the settings (a spell list's "Your spells") fills them in now (section.prepare).
		local anyTip = false
		for _, section in ipairs(tab.sections) do
			if type(section.prepare) == "function" then section.prepare(section) end
			for _, option in ipairs(section.options) do if option.tip then anyTip = true end end
		end
		page.footers[index] = tab.footer or spec.footer or (anyTip and DEFAULT_FOOTER or "Right-click a row to reset it")
		local child = CreateFrame("Frame", nil, scroll)
		child:SetSize(CONTENT, 1)
		child:Hide()
		page.buildTab = index
		-- the open tab's rows and sections the scene poller looks under (only for a strip with scenes: the page's shared
		-- one, else the tab's module's)
		local strip = info.preview and pagePreviews[info.preview] or nil
		local stripSpec = strip and strip.spec or (not info.preview and spec.preview) or nil
		page.buildScenes = (stripSpec and stripSpec.scenes) and { regions = {}, sections = {} } or nil
		page.scenesOf[index] = page.buildScenes
		local raw = info.tabs[index] or {}
		-- A custom tab: the module's area first in the scroll child, its sections under it (a height), or alone filling
		-- the scroll view ("fill": FitFills).
		local top = 0
		local custom = tab.custom and CustomOf(tab.custom)
		if custom then
			local frame = custom.frame
			frame:SetParent(child)
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", child, "TOPLEFT", 0, 0)
			if tab.customHeight == "fill" then
				frame:SetSize(CONTENT, 1)
				page.fills[index] = frame
			else
				frame:SetSize(CONTENT, tonumber(tab.customHeight) or 1)
				top = frame:GetHeight()
			end
			frame:Show()
			page.customFrames[index] = frame
		end
		local y = BuildSections(page, child, tab.sections, raw.regroup ~= nil, top) + 16
		child:SetHeight((custom and #tab.sections == 0) and math.max(1, top) or (y + 40))
		page.children[index] = child
	end
	page.buildScenes = nil
	-- A "fill" area takes the scroll view's height, as the bands above it come and go.
	local function FitFills()
		local height = scroll:GetHeight() or 0
		if height <= 0 then return end
		for index, frame in pairs(page.fills) do
			frame:SetHeight(height)
			page.children[index]:SetHeight(height)
		end
	end
	page.FitFills = FitFills
	scroll:HookScript("OnSizeChanged", FitFills)

	local thumb = Style.Solid(scroll, "OVERLAY", "line")
	thumb:SetWidth(3)
	local function UpdateThumb()
		local range = scroll:GetVerticalScrollRange()
		local visible = scroll:GetHeight()
		if range <= 0 or visible <= 0 then thumb:Hide() return end
		local height = math.max(24, visible * visible / (visible + range))
		thumb:SetHeight(height)
		thumb:ClearAllPoints()
		thumb:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 8, -(scroll:GetVerticalScroll() / range) * (visible - height))
		thumb:Show()
	end
	scroll:SetScript("OnMouseWheel", function(self, delta)
		Motion.Stop(self, "glide") -- the wheel takes over from a glide (Panel.Reveal)
		local range = self:GetVerticalScrollRange()
		self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * ROW * 2)))
		UpdateThumb()
	end)
	scroll:SetScript("OnScrollRangeChanged", UpdateThumb)

	-- The tab chosen, in place: its sections, title buttons, footer, the place of its bands (under its preview). The
	-- preview itself and an overlay come with EnterPage (SwitchTab on screen).
	function page.SetTab(chosen)
		chosen = math.max(1, math.min(tonumber(chosen) or 1, #tabs))
		page.tab = chosen
		page.def = ns.modules[tabs[chosen].src] or page.def
		for index, child in ipairs(page.children) do child:SetShown(index == chosen) end
		scroll:SetScrollChild(page.children[chosen])
		scroll:SetVerticalScroll(0)
		for index, list in pairs(page.tabTitleButtons) do
			for _, button in ipairs(list) do button:SetShown(index == chosen) end
		end
		page.resetButton = page.resetButtons[chosen] -- the open tab's Reset
		if page.dataButton then
			local list = page.tabTitleButtons[chosen] or {}
			local last = list[#list]
			page.dataButton:ClearAllPoints()
			if last then page.dataButton:SetPoint("RIGHT", last, "LEFT", -10, 0) else page.dataButton:SetPoint("TOPRIGHT", page.frame, "TOPRIGHT", 0, 2) end
		end
		footerText:SetText(page.footers[chosen] or "")
		page.PlaceBands()
		for index, button in ipairs(page.tabRowButtons or {}) do button.marker:SetShown(index == chosen) end
		page.lastOff = nil -- the new tab shows its state at once
		FitFills()
		UpdateThumb()
	end
	page.SetTab(1)

	-- The search's jump: the tab, then the scroll that puts y (a place in that tab's child) a third of the way down.
	-- glide (Panel.Reveal): from where the page is, over GLIDE seconds, and only when y is not in sight already (a row
	-- in sight stays where the eye has it); returns how long the glide takes (0: none).
	local GLIDE = 0.36
	function page.ScrollTo(tab, y, glide)
		if tab and page.children[tab] and tab ~= page.tab then SwitchTab(page, tab) end
		local child = page.children[page.tab]
		if not child then return 0 end
		local visible = scroll:GetHeight() or 0
		if visible <= 0 then
			-- a page built this very frame has no size yet: again on the next frame (it is still fading in from 0)
			C_Timer.After(0, function() if (scroll:GetHeight() or 0) > 0 then page.ScrollTo(nil, y) end end)
			return 0
		end
		local range = math.max(0, child:GetHeight() - visible)
		local to = math.max(0, math.min(range, (y or 0) - math.floor(visible / 3)))
		if not glide then
			Motion.Stop(scroll, "glide")
			scroll:SetVerticalScroll(to)
			UpdateThumb()
			return 0
		end
		local from = scroll:GetVerticalScroll()
		if (y or 0) >= from and (y or 0) + ROW <= from + visible then return 0 end
		Motion.Run(scroll, "glide", GLIDE, 0, function(p)
			scroll:SetVerticalScroll(from + (to - from) * p)
			UpdateThumb()
		end)
		return Motion.reduced and 0 or GLIDE
	end

	-- Where the page is scrolled (Panel.RebuildPage keeps it)
	function page.GetScroll() return page.tab, scroll:GetVerticalScroll() end
	function page.SetScroll(tab, offset)
		if tab and page.children[tab] and tab ~= page.tab then SwitchTab(page, tab) end
		local child = page.children[page.tab]
		local visible = scroll:GetHeight() or 0
		local range = child and math.max(0, child:GetHeight() - visible) or 0
		scroll:SetVerticalScroll(math.max(0, math.min(range, offset or 0)))
		UpdateThumb()
	end

	pages[key] = page
	return page
end

-- A page that shows one line instead of its sections: another class's page ("For hunters only. Nothing here runs for
-- this character."), or one whose build failed (why, instead of taking the window down with it).
local function StaticPage(key, text)
	local info = Tree.Page(key)
	local tabs = Tree.Compose(key) or {}
	local page = { id = key, menu = info, tabs = tabs, static = true, bound = {}, risers = {}, tab = 1, def = { page = {} },
		children = {}, scenesOf = {} }
	page.hosts = HostsSet(tabs)
	function page.SetTab(index) page.tab = math.max(1, math.min(tonumber(index) or 1, math.max(1, #tabs))) end
	page.frame = CreateFrame("Frame", nil, window.content)
	page.frame:SetAllPoints()
	page.frame:Hide()
	local title = Style.Text(page.frame, 18, "text")
	title:SetPoint("TOPLEFT", 0, 0)
	title:SetText(info and info.title or tostring(key))
	page.titleText = title
	local body = Style.Text(page.frame, 12, "muted")
	body:SetPoint("TOPLEFT", 0, -30)
	body:SetWidth(CONTENT)
	body:SetJustifyH("LEFT")
	body:SetText(text)
	pages[key] = page
	return page
end

-- What a page shows is either its body (title, tabs, preview, sections) or an overlay, never both. On a page with a
-- shared preview (page.overlayHost) the overlay takes only the tab's content area: the title row, the strip and the tab
-- row stay (controller Ruling 32: Enemy plates' strip shows on every tab, the Cast bar tab's style chooser under it).
local function LeavePage(page)
	if page.overlayShown then
		local def = ns.modules[page.overlayShown]
		local overlay = def and def.page and def.page.overlay
		if overlay and overlay.OnHide then overlay.OnHide() end
		local state = overlays[page.overlayShown]
		if state then
			state.frame:Hide()
			Motion.Stop(state.frame, "fade")
			state.frame:SetAlpha(1)
		end
		if page.overlayHost then
			StopPreview(page)
			page.overlayHost:Hide()
		end
	else
		StopCustom(page)
		StopPreview(page)
	end
	page.frame:Hide()
	-- a page dimmed under the search results comes back whole next time
	Motion.Stop(page.frame, "fade")
	page.frame:SetAlpha(1)
end

-- overlayId: the module whose overlay replaces the whole page, or only the tab's content area on a page with a shared
-- preview (nil: the body).
local function EnterPage(page, overlayId)
	page.overlayShown = overlayId
	page.overlayFrame = nil
	local host = page.overlayHost
	if overlayId then
		local overlay = ns.modules[overlayId].page.overlay
		local state = OverlayOf(overlayId, host ~= nil)
		page.overlayFrame = state.frame
		if host then
			-- under the strip and the tab row, scrolled where it is taller than the room there; the body is not drawn
			page.frame:Show()
			page.bandArea:Hide()
			page.scrollFrame:Hide()
			state.frame:SetParent(host)
			state.frame:ClearAllPoints()
			state.frame:SetSize(CONTENT, state.frame.contentHeight or 1)
			host:SetScrollChild(state.frame)
			host:SetVerticalScroll(0)
			host:Show()
			AttachPreview(page)
			page.calm = true
			RefreshPage(page)
			StartPreview(page)
		else
			page.frame:Hide()
		end
		state.frame:SetAlpha(1)
		state.frame:Show()
		if overlay.OnShow and not state.broken then
			local ok, err = pcall(overlay.OnShow)
			if not ok then ns.HandleError(err) end
			if not ok and not state.showFailed then
				state.showFailed = true
				ns.Print(("page '%s' failed to open (shown once): %s"):format(tostring(ns.Features.TitleOf(overlayId)), tostring(err)))
			end
		end
		return
	end
	page.frame:Show()
	if page.static then return end
	if host then
		host:Hide()
		page.bandArea:Show()
		page.scrollFrame:Show()
	end
	AttachPreview(page)
	page.calm = true -- the page shows its state at once: nothing replays (spec 5)
	RefreshPage(page)
	StartPreview(page)
	StartCustom(page)
end

-- Test mode's look on a page (see the header): every tab's button on or off (one state), and the Test band under the
-- Off band while the state is on and the open tab has stand-ins - its text, or "waits for the end of combat" in a fight.
-- animate: the state or the fight changed under the visible page (the band unfolds or folds as the Off band does, the
-- button's square fills over 120 ms); a page that just opened shows it at once.
local function PaintTest(page, animate)
	if not page or page.static or not page.bands then return end
	for _, button in pairs(page.testButtons or {}) do button:SetOn(testEnabled, animate) end
	local entry = TestEntry(page)
	local band = page.bands.test
	local shown = testEnabled and entry ~= nil
	if shown then
		band:Set("Test mode", (testFight or InCombatLockdown()) and "waits for the end of combat" or entry.text, "info")
	end
	FoldBand(page, band, shown, animate)
	page.LayoutBands()
	PreviewTest(page, animate)
end

-- Panel hears the fight only while the state is on and the window shows (off = free); listening starts from the
-- lockdown. A fight stops every running test (nothing of a test runs in combat, so no secure or Blizzard frame is ever
-- touched there); its end starts the open tab's tests again. Made the first time it is needed.
local testEvents
local ApplyTest -- below: the events call it
local function TestListen()
	local want = testEnabled and window ~= nil and window:IsShown()
	if not want then
		if testEvents then testEvents:UnregisterAllEvents() end
		testFight = false
		return
	end
	if not testEvents then
		testEvents = CreateFrame("Frame")
		testEvents:SetScript("OnEvent", function(_, event)
			testFight = event == "PLAYER_REGEN_DISABLED"
			ApplyTest(current ~= nil and current.frame:IsVisible())
		end)
	end
	if not testEvents:IsEventRegistered("PLAYER_REGEN_DISABLED") then
		testFight = InCombatLockdown() and true or false
		testEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
		testEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
	end
end

-- Runs the open tab's tests while Test mode is on (TestActive), and stops every other running one with
-- Stop(stillWanted): the state, so a test may stay on while the state is (the plates' "keep test mode on" after the
-- window closes) - but never in a fight. A test that fails to start says so once in the chat; the others go on.
function ApplyTest(animate)
	TestListen()
	local entry = current and TestEntry(current)
	local active = current ~= nil and TestActive(current)
	local wanted = {}
	if active then for _, test in ipairs(entry.tests) do wanted[test] = true end end
	local stillWanted = testEnabled and not (testFight or InCombatLockdown())
	stoppingTests = true
	for i = #runningTests, 1, -1 do
		local test = runningTests[i]
		if not wanted[test] then
			table.remove(runningTests, i)
			local ok, err = pcall(test.Stop, stillWanted)
			if not ok then ns.HandleError(err) end
		end
	end
	stoppingTests = false
	if active then
		local isRunning = {}
		for _, test in ipairs(runningTests) do isRunning[test] = true end
		for _, test in ipairs(entry.tests) do
			if not isRunning[test] then
				runningTests[#runningTests + 1] = test
				local ok, err = pcall(test.Start)
				if not ok then
					ns.HandleError(err)
					if not test.startFailed then
						test.startFailed = true
						ns.Print("test mode error (shown once): " .. tostring(err))
					end
				end
			end
		end
	end
	PaintTest(current, animate)
end

-- The window's Test mode (the title row's button, the harness, the self-tests). Each time it comes on is a new session
-- (Panel.TestSession): a stand-in's one-time part - a sound, a chat line - plays once a session, not again after every
-- fight or page change while the state stays on (Task 12's review).
local testSession = 0
function Panel.SetTestMode(value)
	if value and not testEnabled then testSession = testSession + 1 end
	testEnabled = value and true or false
	if window then ApplyTest(current ~= nil and current.frame:IsVisible()) end
end

function Panel.IsTestMode() return testEnabled end

-- A stand-in's one-time part (a sound, a chat line): true the first time a key asks in this Test mode session.
local playedOnce = {}
function Panel.TestOnce(key)
	if playedOnce[key] == testSession then return false end
	playedOnce[key] = testSession
	return true
end

-- The open tab's Test mode button (nil where the tab has no stand-ins), and the tests running now (a new list).
function Panel.TestButton()
	return current and current.testButtons and current.testButtons[current.tab or 1]
end
function Panel.RunningTests()
	local list = {}
	for i, test in ipairs(runningTests) do list[i] = test end
	return list
end

local Build -- defined with the window below

-- The mark and scroll of a jump from the search: target = "switch" (the switch standing for the module: the open
-- tab's own on a page of several tabs, else the page's), "pageSwitch" (the page's title switch: a search hit on the
-- whole page; final review 2026-10-19), { option = option } or { section = section } (the schema's own tables; a row of
-- the open tab first).
local function FindTarget(page, target)
	if target == "pageSwitch" then
		return page.switchCell and { cell = page.switchCell } or nil
	end
	if target == "switch" then
		local cell = (#page.tabs > 1 and page.tabSwitchCell) or page.switchCell
		return cell and { cell = cell } or nil
	end
	if type(target) ~= "table" then return nil end
	if target.option then
		local other
		for _, bound in ipairs(page.bound) do
			if (bound.source or bound.option) == target.option then
				if bound.tab == page.tab then return bound end
				other = other or bound
			end
		end
		return other
	elseif target.section then
		for _, meta in ipairs(page.sectionMeta or {}) do
			if meta.source == target.section then return meta end
		end
	end
end

-- id: a page key, an old page id, a module id or "module.Section" (Menu.Resolve). opts (all optional):
--   how        nil: a page change (sections arrive one after another); "jump": from a search result - the page fades
--              in already scrolled, no slide, and the locator marks the target from 120 ms (one gesture)
--              "keep": a page built again in place (Panel.RebuildPage), or a tab change - no fade, no slide
--   tab        the tab to show (a host tab for a page key, the module's own tab for a module id); target (FindTarget);
--              top: scrolled to the top
--   fromSearch / keepSearch   the search itself asked, or the window reopened: a held query stays
-- Returns false (and does nothing) when the id resolves to no page.
local function ShowPage(id, opts)
	opts = opts or {}
	local key, tab, target = Tree.Resolve(id, opts.tab, opts.target)
	if not (key and Tree.Page(key)) then return false end
	-- A page key that is a module id too, asked without a tab: that module's own tab (callers from before menu v3 name
	-- modules - the threat meter's cog opens Threat > Meter, not the tab last open); any other page key keeps its tab.
	if tab == nil and id == key and ns.modules[id] then
		for index, spec in ipairs(Tree.Compose(key) or {}) do
			if spec.src == id then tab = index break end
		end
	end
	if not (opts.fromSearch or opts.keepSearch) and ns.Search and ns.Search.Dismiss then ns.Search.Dismiss() end
	if current then LeavePage(current) end
	if not pages[key] then
		-- the class a page is wholly for when none of it is this character's (Hunter pets for a mage; Menu.WrongClassOf)
		local classOnly = Tree.WrongClassOf(key)
		if classOnly then
			StaticPage(key, ForClassText(classOnly) .. ". Nothing here runs for this character.")
		else
			local ok, err = pcall(BuildPage, key)
			if not ok then
				ns.HandleError(err)
				pages[key] = nil
				if building then building:Hide() end
				ns.Print(("page '%s' could not be built: %s"):format(tostring(Tree.Page(key).title), tostring(err)))
				StaticPage(key, ("This page could not be built. The rest of SpookieUI is unaffected.\n\n%s"):format(tostring(err)))
			end
		end
	end
	local page = pages[key]
	local changed = current ~= page
	current = page
	if tab and tab ~= page.tab then page.SetTab(tab) end
	EnterPage(page, OverlayToShow(page))
	if opts.how == "jump" then
		-- No slide: the row the jump is for must hold still while it is marked.
		local frame = page.overlayShown and page.overlayFrame or page.frame
		frame:SetAlpha(0)
		Motion.Run(frame, "fade", 0.28, 0, function(p) frame:SetAlpha(p) end)
	elseif changed and opts.how ~= "keep" and not page.overlayShown and page.risers then
		-- Page change (docs/DESIGN.md): the new page's sections arrive one after another.
		local visible = {}
		for _, riser in ipairs(page.risers) do if riser:IsVisible() then visible[#visible + 1] = riser end end
		Motion.Stagger(visible)
	end
	if not page.overlayShown and page.ScrollTo then
		local found = target and FindTarget(page, target)
		if found then
			if found.y then page.ScrollTo(found.tab, found.y) end
			Motion.Locate(found.cell, found.from, found.to, 0.12)
		elseif opts.tab or opts.top then
			page.ScrollTo(page.tab, 0)
		end
	end
	ns.SideMenu.Select(key, window:IsShown())
	ApplyTest()
	return true
end

-- Another tab of a page: on screen, the old tab's preview (or overlay) leaves and the new one's comes, in place (no
-- slide); off screen, only the choice is kept.
function SwitchTab(page, index)
	if not (page.tabs[index] and page.SetTab) or index == page.tab then return end
	if current ~= page or not (window and window:IsShown()) then
		page.SetTab(index)
		return
	end
	ShowPage(page.id, { tab = index, keepSearch = true, how = "keep" })
end

-- A row of the open page brought into sight by the page itself (a click on what it sets in the preview, Unit frames'
-- status numbers): the page glides to it when it is out of sight (page.ScrollTo), then the locator marks it - the
-- same mark as a search's jump, so the eye lands on the controls the click was about. id: a page key or a module id
-- the open page shows; option: the schema's own table.
function Panel.Reveal(id, option)
	if not (window and window:IsShown() and current) or current.overlayShown or current.static then return end
	if not (current.id == id or current.hosts[id]) then return end
	local found = FindTarget(current, { option = option })
	if not found then return end
	local wait = 0
	if found.y and current.ScrollTo then wait = current.ScrollTo(found.tab, found.y, true) or 0 end
	Motion.Locate(found.cell, found.from, found.to, wait)
end

-- A row of another tab of the open page, by what the page shows (a part of a page's shared preview: Enemy plates,
-- Modules/Nameplates/EnemyPreview.lua): that tab opens in place (no page fade, no slide), then the row is found by its
-- composed section's title and its label (a row's `with` control by its own label), glided to and marked as
-- Panel.Reveal does. tab: the tab's title (controller Ruling 16) or its index. Returns whether a row was marked: false
-- on another page, for a row the tab does not have, or when the tab opens under its overlay (the Cast bar tab's style
-- chooser).
function Panel.RevealIn(pageKey, tab, sectionTitle, label)
	local page = current
	if not (window and window:IsShown() and page) or page.static or page.id ~= pageKey then return false end
	local index = tonumber(tab)
	if not index then
		for i, spec in ipairs(page.tabs) do if spec.title == tab then index = i break end end
	end
	if not (index and page.tabs[index]) then return false end
	local option
	for _, section in ipairs(page.tabs[index].sections or {}) do
		if section.title == sectionTitle then
			for _, candidate in ipairs(section.options or {}) do
				if candidate.label == label then option = candidate break end
				for _, extra in ipairs(candidate.with or {}) do
					if extra.label == label then option = extra break end
				end
				if option then break end
			end
		end
		if option then break end
	end
	if not option then return false end
	if index ~= page.tab then SwitchTab(page, index) end
	if current ~= page or page.overlayShown or page.tab ~= index then return false end
	local found = FindTarget(page, { option = option })
	if not (found and found.cell) then return false end
	local wait = 0
	if found.y and page.ScrollTo then wait = page.ScrollTo(found.tab, found.y, true) or 0 end
	Motion.Locate(found.cell, found.from, found.to, wait)
	return true
end

-- Opens a page from outside the window's own menu (the search, the harness). opts: see ShowPage. An id that resolves
-- to no page: false, nothing opened, nothing said.
function Panel.ShowPage(id, opts)
	opts = opts or {}
	local key = Tree.Resolve(id, opts.tab, opts.target)
	if not (key and Tree.Page(key)) then return false end
	if not window then Build() end
	if not window:IsShown() then window:Show() end
	return ShowPage(id, opts)
end

-- A page's rows changed (a spell added to or removed from a list): the page is built again and, when it was on
-- screen, swapped in the same frame at the same tab and scroll - no fade, no slide, no jump - so only the changed
-- rows differ.
local function Rebuild(key)
	local page = pages[key]
	if not page then return end
	local wasCurrent = current == page
	local tab, offset
	if page.GetScroll then tab, offset = page.GetScroll() end
	if wasCurrent then
		LeavePage(page)
		current = nil
	end
	if page.frame then page.frame:Hide() end
	pages[key] = nil
	if wasCurrent and window and window:IsShown() then
		ShowPage(key, { how = "keep", keepSearch = true, tab = tab })
		local rebuilt = pages[key]
		if rebuilt and rebuilt.SetScroll then
			rebuilt.SetScroll(tab, offset)
			-- a page built this very frame may have no size yet: once more on the next frame
			C_Timer.After(0, function() if pages[key] == rebuilt then rebuilt.SetScroll(tab, offset) end end)
		end
	end
end

-- id: a page key, or a module id (every built page showing that module); an id that is both (characterPanel) does both.
function Panel.RebuildPage(id)
	local keys, seen = {}, {}
	if pages[id] then keys[1], seen[id] = id, true end
	if ns.modules[id] then
		for key, page in pairs(pages) do
			if not seen[key] and page.hosts and page.hosts[id] then keys[#keys + 1], seen[key] = key, true end
		end
	end
	for _, key in ipairs(keys) do Rebuild(key) end
end
Panel.OpenPage = Panel.ShowPage

-- The options window (nil before it was first opened): the profile popups hang inside it.
function Panel.Window() return window end

-- The open page's key and title ("enemyPlates", "Enemy plates").
function Panel.CurrentPage()
	return current and current.id, current and current.menu and current.menu.title
end

-- The open page's tab (1 on a page of one tab).
function Panel.CurrentTab()
	return current and current.tab
end

-- Whether the window's open page is the one id opens (a page key, an old id, a module id: Menu.Resolve), and, when
-- that resolves to a tab (a module id always does; a page key given a tab), its open tab is that tab. target (a
-- schema option or section, as ShowPage takes it): the tab holding it (a What's new link: its id, tab and row).
function Panel.Showing(id, tab, target)
	if not current then return false end
	local key, index = Tree.Resolve(id, tab, target)
	if key ~= current.id then return false end
	return index == nil or index == current.tab
end

-- The open page's title (docs/harness/menu.lua); nil on an overlay page.
function Panel.CurrentTitle()
	return current and current.titleText and current.titleText:GetText()
end

-- The open tab's preview scene ("default" or a scene's name; nil for a strip without scenes).
function Panel.CurrentScene()
	return current and current.pv and current.pv.scene
end

-- Preview fit (see "Preview fit"): a preview whose picture changed outside its Update (an item that finished loading)
-- asks for a fresh fit with any frame of its stage; true when it found the stage.
function Panel.RefitPreview(frame)
	for _ = 1, 30 do
		if type(frame) ~= "table" then return false end
		local pv = rawget(frame, "fitPv")
		if pv then
			Fit.Safe(pv, frame, true)
			return true
		end
		frame = frame.GetParent and frame:GetParent()
	end
	return false
end

-- The open strip fitted now (fresh unless false), and its stages with their fit: { { stage, scale, x, y } } (x, y:
-- the stage's top centre from the strip's, strip units, y up). The harness and the self-test.
function Panel.FitPreviewNow(fresh)
	local pv = current and current.pv
	if not pv then return {} end
	Fit.All(pv, fresh ~= false)
	local out = {}
	for _, stage in ipairs(Fit.Stages(pv)) do
		local now = stage.fitNow
		out[#out + 1] = { stage = stage, shown = stage:IsVisible(), scale = now and now.s or 1, x = now and now.x or 0, y = now and now.y or 0 }
	end
	return out, pv.frame, pv.mark
end

-- Shows the open tab's scene at once, as resting on one of its rows would (the self-tests: the threat orb scene).
-- It stays until the pointer rests on a row of another scene.
function Panel.ShowScene(name)
	if current and current.pv and current.pv.sceneFrames then SwitchScene(current.pv, name, true) end
	return Panel.CurrentScene()
end

-- Test mode: the open tab's stand-ins hold one scene of its strip while they run (Enemy plates' tabs, each its own
-- scene of the one shared strip: EnemyPreview.SetScene(name, true) from the tab's test): it shows at once and is the
-- strip's default then, and no hover or value change moves it, as a strip's own scenes.test is held. nil lets it go
-- (the test's Stop); a fight or the tests stopping let it go too. Asked while the tab's stand-ins do not run, or for a
-- scene the strip lacks: nothing changes. Returns the scene on show.
function Panel.HoldScene(name)
	local pv = current and current.pv
	if not (pv and pv.sceneFrames) or current.overlayShown then return Panel.CurrentScene() end
	local active = TestActive(current)
	if name and not (active and SceneSpec(pv, name)) then return Panel.CurrentScene() end
	pv.testScene = name or (SceneSpec(pv, "test") and "test" or nil)
	LockTest(pv, active and pv.testScene ~= nil, false)
	return Panel.CurrentScene()
end

-- A built page (nil before it was first opened), by page key or by any id that opens it: its rows on every tab, as
-- page.bound holds them (the harness measures every option's texts in their cells, docs/harness/optionsfit.lua).
function Panel.BuiltPage(id)
	if pages[id] then return pages[id] end
	local key = Tree.Resolve(id)
	return key and pages[key] or nil
end

-- A row of the open page, the open tab's first.
local function OpenBound(test)
	if not current then return nil end
	for pass = 1, 2 do
		for _, bound in ipairs(current.bound or {}) do
			if ((pass == 1) == (bound.tab == current.tab)) and test(bound) then return bound end
		end
	end
end

-- The row cell of the open page's option with this label (the harness hovers it).
function Panel.CellFor(label)
	local bound = OpenBound(function(b) return b.option.label == label end)
	return bound and bound.cell
end

-- The note, control and cell of the open page's option with this key (the harness measures a note's room).
function Panel.NoteFor(key)
	local bound = OpenBound(function(b) return b.option.key == key and not b.inline end)
	if bound then return bound.note, bound.widget, bound.cell end
end

-- The changed dot of the open page's row with this label (the harness and the self-test click it).
function Panel.DotFor(label)
	if not current then return nil end
	for pass = 1, 2 do
		for _, entry in ipairs(current.dots or {}) do
			if ((pass == 1) == (entry.tab == current.tab)) and entry.option.label == label then return entry.dot end
		end
	end
end

-- The open page's switches and bands (the harness): the title row's switch, the open tab's own switch (a page of
-- several tabs), and a band: "off", "test", "requires", "notice" (the first of each).
function Panel.PageSwitch() return current and current.pageSwitch end
function Panel.TabSwitch() return current and current.tabSwitch end
function Panel.Band(name)
	if not (current and current.bands) then return nil end
	if name == "off" or name == "test" then return current.bands[name] end
	local list = current.bandList and current.bandList[name]
	return list and list[1]
end

-- The header's Reload text and its secure layer (the self-test and the harness).
function Panel.ReloadButton()
	return window and window.reload, window and window.reloadLayer
end

-- One look under the pointer for the preview scene at once, without waiting for the poller (the harness).
function Panel.PollScenes()
	return PollScenesNow()
end

-- The page under the search results: faded toward alpha `to` over duration (it stays shown, at its scroll).
function Panel.FadePage(to, duration)
	if not current then return end
	local frame = current.overlayShown and current.overlayFrame or current.frame
	if not frame then return end
	local from = frame:GetAlpha()
	Motion.Run(frame, "fade", duration, 0, function(p) frame:SetAlpha(from + (to - from) * p) end)
end

-- After settings changed under the window (a reset, the setup, a switch): the open page and every menu row.
-- Nothing while the window is hidden: its OnShow repaints the open page and the side menu (final review 2026-10-19).
function Panel.RefreshAll()
	if not (window and window:IsShown()) then return end
	-- The page body too while an overlay covers it (hidden: nothing moves), so its switches and bands are true when
	-- the overlay closes and for whoever asks (the cast bar tab under its style chooser). The side menu is refreshed
	-- below, not on the next frame too.
	if current then RefreshPage(current, false) end
	if current and current.overlayShown then
		-- An overlay page that shows settings (the Modules overview) repaints too.
		local def = ns.modules[current.overlayShown]
		local overlay = def and def.page and def.page.overlay
		if overlay and overlay.Refresh then overlay.Refresh() end
	end
	-- Every menu row (no page open, or one the change does not touch): states, counts, the order (UI/SideMenu.lua).
	ns.SideMenu.Refresh(true)
	Panel.UpdateReloadBar()
end

-- id: a page key, or a module id: the open page is repainted when it shows that module (its body also under an
-- overlay, as RefreshAll does). Nothing while the window is hidden (its OnShow repaints).
function Panel.RefreshPage(id)
	if not (window and window:IsShown()) then return end
	if current and (current.id == id or (current.hosts and current.hosts[id])) then RefreshPage(current) end
end

-- id: the module whose overlay replaces the open page (it must show that module: the Vendor tab's restock editor, the
-- XP bar's levels, the cast bar's style chooser).
function Panel.OpenOverlay(id)
	if not current or current.overlayShown or current.static then return end
	if not (current.id == id or (current.hosts and current.hosts[id])) then return end
	local def = ns.modules[id]
	if not (def and def.page and def.page.overlay) then return end
	LeavePage(current)
	EnterPage(current, id)
	ApplyTest() -- the stand-ins wait under an overlay (its tab's button is under it too)
end

-- Back to the page body from the module's overlay. With fromFrame, the preview strip starts at that frame's place and
-- size and grows into its own, and the sections come in one after another.
function Panel.CloseOverlay(id, fromFrame)
	local page = current
	if not page or page.overlayShown ~= id then return end
	local left, top, width, height
	if fromFrame then
		left, top, width, height = fromFrame:GetLeft(), fromFrame:GetTop(), fromFrame:GetWidth(), fromFrame:GetHeight()
	end
	LeavePage(page)
	EnterPage(page, nil)
	ApplyTest()
	local pv = page.pv
	if not (left and top and width and height and pv) then return end

	local preview = pv.frame
	local restX, restY = 0, pv.restY -- where AttachPreview puts the strip
	local dx = left - page.frame:GetLeft() - restX
	local dy = top - page.frame:GetTop() - restY
	Motion.Tween(0.32, 0, function(p)
		local q = 1 - p
		preview:SetPoint("TOPLEFT", page.frame, "TOPLEFT", restX + dx * q, restY + dy * q)
		local rest = pv.height or PREVIEW
		preview:SetSize(CONTENT + (width - CONTENT) * q, rest + (height - rest) * q)
		-- the picture grows with the strip (its fit, scaled by the strip's width)
		pv.fitGrow = p < 1 and (CONTENT + (width - CONTENT) * q) / CONTENT or nil
		for _, stage in ipairs(Fit.Stages(pv)) do
			local now = stage.fitNow
			if now then Fit.Place(pv, stage, now.s, now.x, now.y) end
		end
	end)
	local visible = {}
	for _, riser in ipairs(page.risers) do if riser:IsVisible() then visible[#visible + 1] = riser end end
	Motion.Stagger(visible, 0.14)
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------

-- The menu column is UI/SideMenu.lua (menu v3, plan 2026-10-19 Task 15): Overview, the Interface label and its six
-- categories with their pages on a rail, Guides & tools, SpookieUI. These stay for the search and What's new.

-- While search results show (docs/design-audit/2026-09-28-options-search.md, motion v2): each page with hits carries
-- its count at its row's right end, pages without hits go faint, a folded category (or Guides & tools) carries the sum
-- of its pages, and the chosen page is not marked. counts: id -> hits (a page key, or an id that opens one), or nil
-- when the results are gone.
function Panel.SetNavCounts(counts)
	ns.SideMenu.SetCounts(counts)
end

-- A short word at a menu row's right end (What's new: "New" until the page is seen); text nil takes it away. Kept
-- while the window is not built.
function Panel.SetNavTag(id, text, colorKey)
	ns.SideMenu.SetTag(id, text, colorKey)
end

function Panel.NavTag(id) return ns.SideMenu.Tag(id) end

-- docs/harness/cleanup1019.lua: the menu built once more on a stand-in parent (as another class sees it: 2026-10-19,
-- a non-hunter's menu failed at Hunter pets), the window's own menu kept. Returns pcall's answers.
function Panel.NavigationForTest(parent)
	if not window then Build() end
	return ns.SideMenu.BuildForTest(parent)
end

function Build()
	window = CreateFrame("Frame", "SpookieUIPanel", UIParent)
	window:SetSize(WIDTH, HEIGHT)
	window:SetPoint("CENTER")
	-- Above Blizzard's DIALOG-strata frames, so nothing cuts through the window.
	window:SetFrameStrata("FULLSCREEN_DIALOG")
	window:SetFrameLevel(20)
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:Hide()
	tinsert(UISpecialFrames, "SpookieUIPanel") -- Escape closes it
	Style.Solid(window, "BACKGROUND", "bg"):SetAllPoints()
	Style.Border(window, "line")

	-- Header (also the drag handle)
	local header = CreateFrame("Frame", nil, window)
	header:SetPoint("TOPLEFT")
	header:SetPoint("TOPRIGHT")
	header:SetHeight(HEADER)
	header:EnableMouse(true)
	header:RegisterForDrag("LeftButton")
	Style.Solid(header, "BACKGROUND", "rail"):SetAllPoints()
	-- See-through while it is being moved or resized, so it can be put where the thing behind it stays visible.
	header:SetScript("OnDragStart", function() window:SetAlpha(0.4) window:StartMoving() end)
	header:SetScript("OnDragStop", function()
		window:StopMovingOrSizing()
		window:SetAlpha(1)
		Panel.SaveWindow()
	end)
	-- Double-click on the header: the window back to its size and place, with a short settle. A Frame has no
	-- OnDoubleClick script (Buttons do), so two releases within a third of a second count as one (0.14.60).
	header:SetScript("OnMouseUp", function(self, button)
		if button ~= "LeftButton" then return end
		local now = GetTime()
		if self.lastClick and now - self.lastClick < 0.35 then
			self.lastClick = nil
			Panel.ResetWindow()
			if Panel.HideResizeHint then Panel.HideResizeHint() end
		else
			self.lastClick = now
		end
	end)
	local headerLine = Style.Solid(header, "BORDER", "line")
	headerLine:SetPoint("BOTTOMLEFT")
	headerLine:SetPoint("BOTTOMRIGHT")
	headerLine:SetHeight(1)
	header.line = headerLine -- the resize hint's taps dip it

	local logo = header:CreateTexture(nil, "ARTWORK")
	logo:SetSize(26, 26)
	logo:SetPoint("LEFT", 14, 0)
	logo:SetTexture(Style.MEDIA .. "Logo.png")

	local name = Style.Text(header, 15, "text")
	name:SetPoint("LEFT", logo, "RIGHT", 10, 0)
	name:SetText("SpookieUI")
	local version = Style.Text(header, 11, "muted")
	version:SetPoint("BOTTOMLEFT", name, "BOTTOMRIGHT", 8, 1)
	version:SetText("v" .. ns.VERSION)
	-- The profile in use, in the version's tooltip (wave 7: Profiles.lua).
	local versionHover = CreateFrame("Frame", nil, header)
	versionHover:SetPoint("TOPLEFT", version, "TOPLEFT", -2, 4)
	versionHover:SetPoint("BOTTOMRIGHT", version, "BOTTOMRIGHT", 2, -4)
	versionHover:EnableMouse(true)
	versionHover:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine("SpookieUI " .. ns.VERSION, 1, 1, 1)
		local profile = ns.Profiles and ns.Profiles.Active()
		if profile then GameTooltip:AddLine("Profile: " .. ns.Profiles.SafeName(profile), 0.86, 0.87, 0.88) end
		GameTooltip:Show()
	end)
	versionHover:SetScript("OnLeave", function() GameTooltip:Hide() end)
	window.versionHover = versionHover

	local close = CreateFrame("Button", nil, header)
	close:SetSize(24, 24)
	close:SetPoint("RIGHT", -10, 0)
	close.text = Style.Text(close, 16, "muted")
	close.text:SetPoint("CENTER")
	close.text:SetText("x")
	close:SetScript("OnEnter", function(self) self.text:SetTextColor(Style.Color("text")) end)
	close:SetScript("OnLeave", function(self) self.text:SetTextColor(Style.Color("muted")) end)
	close:SetScript("OnClick", function() window:Hide() end)

	-- Test mode left the header for the pages' title rows (menu v3, spec 4c: the button beside Reset).
	Panel.BuildReload(header, close)
	Panel.BuildMove(header, window.reload)

	-- Resize grip: the height can change (pages scroll), the width is what the pages are laid out for.
	window:SetResizable(true)
	window:SetResizeBounds(WIDTH, 420, WIDTH, 1400)
	local grip = CreateFrame("Button", nil, window)
	grip:SetSize(16, 16)
	grip:SetPoint("BOTTOMRIGHT", -2, 2)
	for i = 1, 3 do
		local line = Style.Solid(grip, "ARTWORK", "muted")
		line:SetSize(2, 2)
		line:SetPoint("BOTTOMRIGHT", -(i - 1) * 4 - 2, 2)
		local line2 = Style.Solid(grip, "ARTWORK", "muted")
		line2:SetSize(2, 2)
		line2:SetPoint("BOTTOMRIGHT", -2, (i - 1) * 4 + 2)
	end
	grip:SetScript("OnMouseDown", function() window:SetAlpha(0.4) window:StartSizing("BOTTOM") end)
	grip:SetScript("OnMouseUp", function()
		window:StopMovingOrSizing()
		window:SetAlpha(1)
		Panel.SaveWindow()
		-- The first resize ever: show how to get the window back (once, remembered with the window's place).
		local db = ns.GetDB("launchers")
		if db and not db.resizeHintShown then
			db.resizeHintShown = true
			Panel.ShowResizeHint()
		end
	end)
	window.header, window.grip = header, grip

	-- Navigation
	local nav = CreateFrame("Frame", nil, window)
	window.nav = nav
	nav:SetPoint("TOPLEFT", 0, -HEADER)
	nav:SetPoint("BOTTOMLEFT")
	nav:SetWidth(NAV)
	Style.Solid(nav, "BACKGROUND", "rail"):SetAllPoints()
	-- A short window must not spill the menu out of its bottom: clip it and let the wheel scroll it.
	nav:SetClipsChildren(true)
	nav:EnableMouseWheel(true)
	nav.offset = 0
	nav:SetScript("OnMouseWheel", function(self, delta)
		local overflow = math.max(0, (self.contentHeight or 0) - self:GetHeight())
		self.offset = math.max(0, math.min(overflow, self.offset - delta * 52))
		self.inner:SetPoint("TOPLEFT", 0, self.offset)
	end)
	nav.inner = CreateFrame("Frame", nil, nav)
	nav.inner:SetPoint("TOPLEFT", 0, 0)
	nav.inner:SetSize(NAV, 1)
	local navLine = Style.Solid(nav, "BORDER", "line")
	navLine:SetPoint("TOPRIGHT")
	navLine:SetPoint("BOTTOMRIGHT")
	navLine:SetWidth(1)
	ns.SideMenu.Build(nav.inner)

	window.content = CreateFrame("Frame", nil, window)
	window.content:SetPoint("TOPLEFT", NAV + PAD, -(HEADER + 14))
	window.content:SetPoint("BOTTOMRIGHT", -PAD, PAD)
	Panel.BuildReloadBar()

	window:SetScript("OnShow", function()
		-- A state changed while the window was hidden is drawn at rest: nothing replays on open (spec 5).
		ns.SideMenu.Refresh(false)
		Panel.RestoreWindow()
		-- First opening lands on the menu's first entry (the Overview), not on the first module registered.
		ShowPage(current and current.id or "overview", { keepSearch = true, tab = current and current.tab })
		Panel.UpdateReloadBar()
	end)
	window:SetScript("OnHide", function()
		if ns.Search and ns.Search.OnWindowHide then ns.Search.OnWindowHide() end
		if current then LeavePage(current) end
		-- Stops the running tests with Stop(state) and stops hearing the fight (the plates' samples may stay on: their
		-- "keep test mode on", TestMode.lua); shown again, the open tab's tests start again.
		ApplyTest()
	end)

	-- The options search (UI/Search.lua): its field in the header, 16 before Move; its results over the page.
	if ns.Search and ns.Search.Attach then ns.Search.Attach(window, header, window.moveButton or window.reload, window.content) end
	window:HookScript("OnHide", function() Panel.HideReloadLayer() end)
	-- The header's Reload and Move listen to combat only while the window shows (audit 2026-10-08 L6, Task 28).
	window:HookScript("OnShow", function() window.reloadListen() window.moveListen() end)
	window:HookScript("OnHide", function() window.reloadListen() window.moveListen() end)
	Panel.ApplyScale(false)
end

--------------------------------------------------------------------------------
-- Reload in the header (wave 1): a text button; while the pointer is on it, out of combat, a secure /reload macro
-- button is laid over it (SecureActionButtonTemplate, type "macro", rulebook 4: ReloadUI wants a hardware event, and
-- EllesmereUI's macro button is the known-good route). The layer is parented to UIParent and placed by absolute
-- coordinates - never anchored to the window, so the window never becomes protected (Panel.Toggle's 2026-10-05
-- ADDON_ACTION_BLOCKED). It hides as the pointer leaves, and at PLAYER_REGEN_DISABLED (still allowed then). In combat
-- the word goes faint, its tooltip says "After combat", and no layer is laid.
--------------------------------------------------------------------------------

local reloadEvents = CreateFrame("Frame")
-- PLAYER_REGEN_DISABLED .. ENABLED: the event comes before InCombatLockdown() turns true, so the fight counts from it.
local reloadFight = false
local function InFight() return reloadFight or InCombatLockdown() end
-- Why a reload is asked for (Panel.AskReload; nil: nobody asks): the word in attention colour, the reason in its tooltip.
local reloadReason

-- The reload bar's button: like the header's Reload it goes faint in a fight (muted at rest, text under the pointer).
local function PaintReloadBar()
	local bar = window and window.reloadBar
	if not bar then return end
	bar.button.text:SetTextColor(Style.Color(InFight() and "faint" or (bar.button.hovered and "text" or "muted")))
end

local function PaintReload()
	PaintReloadBar()
	local reload = window and window.reload
	if not reload then return end
	local key = InFight() and "faint" or (reload.hovered and "text" or (reloadReason and "attention" or "muted"))
	reload.text:SetTextColor(Style.Color(key))
end

local function ReloadTip(owner)
	GameTooltip:SetOwner(owner, "ANCHOR_BOTTOM")
	if InFight() then
		GameTooltip:AddLine("Reload", 0.86, 0.87, 0.88)
		GameTooltip:AddLine("After combat", 0.52, 0.54, 0.57)
	else
		GameTooltip:AddLine("Reload the interface", 0.86, 0.87, 0.88)
	end
	if reloadReason then GameTooltip:AddLine(reloadReason, 0.52, 0.54, 0.57, true) end
	GameTooltip:Show()
end

local function ReloadLayer()
	if window.reloadLayer then return window.reloadLayer end
	if InCombatLockdown() then return nil end
	local layer = CreateFrame("Button", "SpookieUIReloadButton", UIParent, "SecureActionButtonTemplate")
	layer:RegisterForClicks("AnyUp", "AnyDown") -- rulebook: secure buttons act on exactly one of the two
	layer:SetAttribute("type", "macro")
	layer:SetAttribute("macrotext", "/reload")
	layer:SetFrameStrata("FULLSCREEN_DIALOG")
	layer:Hide()
	-- owner: the Reload it lies over (the header's, or the reload bar's button).
	layer:SetScript("OnEnter", function(self)
		local owner = self.owner or window.reload
		owner.hovered = true
		PaintReload()
		ReloadTip(self)
	end)
	layer:SetScript("OnLeave", function(self)
		local owner = self.owner or window.reload
		owner.hovered = false
		PaintReload()
		GameTooltip:Hide()
		Panel.HideReloadLayer()
	end)
	window.reloadLayer = layer
	return layer
end

-- Lays the secure layer over a Reload (the header's word by default, or the reload bar's button), in UIParent's units.
local function LayReload(target)
	target = target or window.reload
	if InFight() or not target:IsVisible() then return false end
	local layer = ReloadLayer()
	if not layer then return false end
	local left, bottom, width, height = target:GetRect()
	if not (left and bottom and width and height) then return false end
	local k = target:GetEffectiveScale() / UIParent:GetEffectiveScale()
	layer.owner = target
	layer:ClearAllPoints()
	layer:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * k, bottom * k)
	layer:SetSize(width * k, height * k)
	layer:SetFrameLevel(window:GetFrameLevel() + 100)
	layer:Show()
	return true
end
Panel.LayReload = LayReload

function Panel.HideReloadLayer()
	local layer = window and window.reloadLayer
	if layer and layer:IsShown() and not InCombatLockdown() then layer:Hide() end
end

-- Whether the window's one combat listener (the header's Reload, the menu's repaint) listens now (the harness).
function Panel.CombatListening() return reloadEvents:IsEventRegistered("PLAYER_REGEN_DISABLED") and true or false end

-- Something left traces only a reload clears (0.80.0: the self-test's run, UI/SelfTest.lua): the options window shows
-- (out of combat) with its Reload word in attention colour and the reason in its tooltip, until the reload. Never an
-- automatic reload. Returns true when the window is up.
function Panel.AskReload(reason)
	reloadReason = reason or "Reload to clear what was changed"
	if InCombatLockdown() then return false end
	if not window then Build() end
	if not window:IsShown() then window:Show() end
	PaintReload()
	return window:IsShown() and true or false
end

function Panel.BuildReload(header, anchor)
	local reload = CreateFrame("Button", nil, header)
	reload.text = Style.Text(reload, 12, "muted")
	reload.text:SetPoint("CENTER")
	reload.text:SetText("Reload")
	reload:SetSize(math.ceil(reload.text:GetStringWidth()) + 6, 22)
	reload:SetPoint("RIGHT", anchor, "LEFT", -16, 0)
	reload:SetScript("OnEnter", function(self)
		self.hovered = true
		PaintReload()
		if not LayReload() then ReloadTip(self) end -- the layer, once laid, takes the pointer and shows the tip
	end)
	reload:SetScript("OnLeave", function(self)
		self.hovered = false
		PaintReload()
		GameTooltip:Hide()
	end)
	-- Without the layer (it could not be laid): a click is still a hardware event, out of combat.
	reload:SetScript("OnClick", function()
		if InCombatLockdown() then ns.Print("reload after combat.") return end
		ReloadUI()
	end)
	window.reload = reload
	-- Combat's start and end only while the window (or the layer over its Reload) shows: audit 2026-10-08 L6, plan
	-- 2026-10-12 Task 28. Shown again, the fight flag starts from the lockdown.
	-- Build hooks it on the window's OnShow / OnHide (after its own SetScript there).
	-- The same listener is the menu's (final review 2026-10-19): the fight flag goes to Menu.SetFight while the window
	-- shows (the switches, the Off band's Turn on, the overview's lines die from the event, before the lockdown), and
	-- the open page, the overview and the side menu repaint when combat starts and ends. Hidden: the flag is false.
	function window.reloadListen()
		local layer = window.reloadLayer
		if window:IsShown() or (layer and layer:IsShown()) then
			if not reloadEvents:IsEventRegistered("PLAYER_REGEN_DISABLED") then reloadFight = InCombatLockdown() and true or false end
			reloadEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
			reloadEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
			PaintReload()
		else
			reloadEvents:UnregisterAllEvents()
		end
		Tree.SetFight(window:IsShown() and reloadFight)
	end
	window.reloadListen()
	reloadEvents:SetScript("OnEvent", function(_, event)
		-- Combat starting: the layer goes now, while hiding a secure frame is still allowed.
		reloadFight = event == "PLAYER_REGEN_DISABLED"
		if reloadFight then
			local layer = window.reloadLayer
			if layer and layer:IsShown() then layer:Hide() end
		end
		PaintReload()
		Tree.SetFight(window:IsShown() and reloadFight)
		if window:IsShown() then Panel.RefreshAll() end
	end)
	PaintReload()
end

-- The reload bar (spec 2026-10-11 section 2; Leatrix's pattern, never a popup per change): one line at the window's
-- foot, over the page's hint line, shown only while a switch that takes effect at the next reload differs from what was
-- loaded (Features.lua F.PendingReload; none in phase 1). Its Reload lays the same secure /reload layer as the header's.
-- A Band is a 10 % tint, so an opaque bg layer lies under it (the hint line must not show through). It arrives from the
-- window's foot (fade + 6 up, 200 ms) and leaves with a 140 ms fade; Reduce motion makes both instant.
function Panel.BuildReloadBar()
	local bar = Widgets.Band(window.content, CONTENT)
	bar.under = Style.Solid(bar, "BACKGROUND", "bg")
	bar.under:SetDrawLayer("BACKGROUND", -8) -- under the band's own tint
	bar.under:SetAllPoints()
	bar:SetPoint("BOTTOMLEFT", window.content, "BOTTOMLEFT", 0, 0)
	bar:SetFrameLevel(window.content:GetFrameLevel() + 50)
	bar:Hide()
	bar.button:HookScript("OnEnter", function(self)
		self.hovered = true
		PaintReload()
		if not LayReload(self) then ReloadTip(self) end -- the layer, once laid, takes the pointer and shows the tip
	end)
	bar.button:HookScript("OnLeave", function(self)
		self.hovered = false
		PaintReload()
		GameTooltip:Hide()
	end)
	window.reloadBar = bar
	PaintReload()
	Panel.UpdateReloadBar()
end

local function PlaceReloadBar(bar, lift)
	bar:ClearAllPoints()
	bar:SetPoint("BOTTOMLEFT", window.content, "BOTTOMLEFT", 0, -lift)
end

function Panel.UpdateReloadBar()
	local bar = window and window.reloadBar
	if not bar then return end
	local count = ns.Features and ns.Features.PendingReload() or 0
	if count == 0 then
		if bar.wanted then
			bar.wanted = false
			Motion.Run(bar, "slide", 0.14, 0, function(p) bar:SetAlpha(1 - p) end, function()
				if not bar.wanted then bar:Hide() end
			end)
		end
		return
	end
	bar:Set(("%d change%s take%s effect after /reload"):format(count, count == 1 and "" or "s", count == 1 and "s" or ""), nil, "attention", "Reload", function()
		if InCombatLockdown() then ns.Print("reload after combat.") return end
		ReloadUI()
	end)
	PaintReload()
	if not bar.wanted then
		bar.wanted = true
		bar:Show()
		Motion.Run(bar, "slide", 0.2, 0, function(p)
			bar:SetAlpha(p)
			PlaceReloadBar(bar, 6 * (1 - p))
		end)
	end
end

function Panel.ReloadBar() return window and window.reloadBar end

--------------------------------------------------------------------------------
-- Move in the header (wave 7, docs/mockups/wave7.html "3. One move mode", UI/MoveMode.lua): a text button left of
-- Reload, the same look; it opens the move mode (and closes it while open). In combat it is faint, its tooltip says
-- "After combat". A plain button: nothing secure.
--------------------------------------------------------------------------------

local moveFight = false
local moveEvents = CreateFrame("Frame")

function Panel.PaintMove()
	local move = window and window.moveButton
	if not move then return end
	local fight = moveFight or InCombatLockdown()
	local on = ns.MoveMode and ns.MoveMode.IsActive() or false
	local key = fight and "faint" or (on and "accent" or (move.hovered and "text" or "muted"))
	move.text:SetTextColor(Style.Color(key))
end

function Panel.BuildMove(header, anchor)
	local move = CreateFrame("Button", nil, header)
	move.text = Style.Text(move, 12, "muted")
	move.text:SetPoint("CENTER")
	move.text:SetText("Move")
	move:SetSize(math.ceil(move.text:GetStringWidth()) + 6, 22)
	move:SetPoint("RIGHT", anchor, "LEFT", -16, 0)
	move:SetScript("OnEnter", function(self)
		self.hovered = true
		Panel.PaintMove()
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		if moveFight or InCombatLockdown() then
			GameTooltip:AddLine("Move", 0.86, 0.87, 0.88)
			GameTooltip:AddLine("After combat", 0.52, 0.54, 0.57)
		else
			GameTooltip:AddLine("Move SpookieUI's elements on the screen", 0.86, 0.87, 0.88)
			GameTooltip:AddLine("Also in Blizzard's Edit Mode, and /spookie move", 0.52, 0.54, 0.57)
		end
		GameTooltip:Show()
	end)
	move:SetScript("OnLeave", function(self)
		self.hovered = false
		Panel.PaintMove()
		GameTooltip:Hide()
	end)
	move:SetScript("OnClick", function()
		if moveFight or InCombatLockdown() then return end
		GameTooltip:Hide()
		if ns.MoveMode then ns.MoveMode.Toggle() end
	end)
	window.moveButton = move
	-- Combat's start and end only while the window shows (audit 2026-10-08 L6, plan 2026-10-12 Task 28).
	-- Build hooks it on the window's OnShow / OnHide (after its own SetScript there).
	function window.moveListen()
		if window:IsShown() then
			if not moveEvents:IsEventRegistered("PLAYER_REGEN_DISABLED") then moveFight = InCombatLockdown() and true or false end
			moveEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
			moveEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
			Panel.PaintMove()
		else
			moveEvents:UnregisterAllEvents()
		end
	end
	window.moveListen()
	moveEvents:SetScript("OnEvent", function(_, event)
		moveFight = event == "PLAYER_REGEN_DISABLED"
		Panel.PaintMove()
	end)
	Panel.PaintMove()
end

-- The header's Move (the self-test and the harness).
function Panel.MoveButton() return window and window.moveButton end

--------------------------------------------------------------------------------
-- Window scale (wave 1, SpookieUI > General > Window > Scale): 50-200 %, the window kept on the screen (a scale that
-- would not fit is lowered to one that does). It grows or shrinks from its top left corner over 200 ms, so nothing
-- moves under the pointer that chose it. The place is saved in UIParent units (left, top), whatever the scale.
--------------------------------------------------------------------------------

local SCALE_MIN, SCALE_MAX = 0.5, 2

-- The scale to use: the saved percent, clamped to 50-200 % and to what fits the screen at the window's height.
function Panel.ClampScale(percent, height)
	local scale = (tonumber(percent) or 100) / 100
	scale = math.max(SCALE_MIN, math.min(SCALE_MAX, scale))
	local screenW, screenH = UIParent:GetWidth(), UIParent:GetHeight()
	if type(screenW) == "number" and screenW > 0 and type(screenH) == "number" and screenH > 0 then
		local fit = math.min(screenW / WIDTH, screenH / math.max(420, height or HEIGHT))
		if fit > 0 then scale = math.min(scale, math.max(SCALE_MIN, fit)) end
	end
	return scale
end

local function SavedPercent()
	local db = ns.GetDB("launchers")
	return db and db.windowScale or 100
end

-- The window's top left corner in UIParent units, kept on the screen for a window of this scale.
local function ClampedCorner(scale, left, top)
	local screenW, screenH = UIParent:GetWidth(), UIParent:GetHeight()
	local w, h = WIDTH * scale, window:GetHeight() * scale
	left = math.max(0, math.min(screenW - w, left))
	top = math.max(h, math.min(screenH, top))
	return left, top
end

-- animate: the 200 ms tween (a choice in the dropdown); else at once (the window opening).
function Panel.ApplyScale(animate)
	if not window then return end
	local to = Panel.ClampScale(SavedPercent(), window:GetHeight())
	local from = window:GetScale() or 1
	local left, top = window:GetLeft(), window:GetTop()
	if not (left and top) then
		window:SetScale(to)
		return
	end
	left, top = left * from, top * from -- UIParent units
	local function Place(scale)
		local l, t = ClampedCorner(scale, left, top)
		window:SetScale(scale)
		window:ClearAllPoints()
		window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l / scale, t / scale)
	end
	if not animate or math.abs(to - from) < 0.001 then
		Motion.Stop(window, "scale")
		Place(to)
		return
	end
	Motion.Run(window, "scale", 0.2, 0, function(p) Place(from + (to - from) * p) end, function()
		Place(to)
		Panel.SaveWindow()
	end, Motion.EaseOut)
end

-- Position and height, kept with the Shortcuts module's settings.
function Panel.SaveWindow()
	local db = ns.GetDB("launchers")
	if not db then return end
	-- In UIParent units (the window's own coordinates times its scale), so a scale change keeps the place.
	local scale = window:GetScale() or 1
	local left, top = window:GetLeft(), window:GetTop()
	if not (left and top) then return end
	db.window = { left = left * scale, top = top * scale - UIParent:GetHeight(), height = window:GetHeight() }
end

function Panel.RestoreWindow()
	local db = ns.GetDB("launchers")
	local saved = db and db.window
	local scale = Panel.ClampScale(SavedPercent(), saved and saved.height or window:GetHeight())
	window:SetScale(scale)
	if not saved then return end
	window:SetHeight(math.max(420, saved.height or HEIGHT))
	local left, top = ClampedCorner(scale, saved.left, saved.top + UIParent:GetHeight())
	window:ClearAllPoints()
	window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left / scale, top / scale)
end

-- Back to the window's own size and place, with a short settle (a hair small, then back to size).
function Panel.ResetWindow()
	if not window then return end
	local db = ns.GetDB("launchers")
	if db then db.window = nil end
	-- The window travels and resizes into its place instead of jumping: position and height tween together over
	-- half a second with a spring settle, then the anchor is set cleanly to CENTER.
	local fromLeft, fromTop, fromHeight = window:GetLeft(), window:GetTop(), window:GetHeight()
	-- In the window's own units (its scale, wave 1): the centre of the screen at its own size.
	local s = window:GetScale() or 1
	local toLeft, toTop = (UIParent:GetWidth() / s - WIDTH) / 2, (UIParent:GetHeight() / s + HEIGHT) / 2
	if not (fromLeft and fromTop) then
		window:ClearAllPoints()
		window:SetPoint("CENTER")
		window:SetHeight(HEIGHT)
		return
	end
	window.resetting = (window.resetting or 0) + 1
	local run = window.resetting
	Motion.Tween(0.28, 0, function(p) -- 280 ms, the size-and-place timing (docs/DESIGN.md)
		if window.resetting ~= run then return end
		window:ClearAllPoints()
		window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", fromLeft + (toLeft - fromLeft) * p, fromTop + (toTop - fromTop) * p)
		window:SetHeight(fromHeight + (HEIGHT - fromHeight) * p)
	end, function()
		if window.resetting ~= run then return end
		window:ClearAllPoints()
		window:SetPoint("CENTER")
		window:SetHeight(HEIGHT)
	end, Motion.EaseOutBack)
end

--------------------------------------------------------------------------------
-- The resize hint: the first time the window is resized, a pointer fades in at the grip, glides up to the header
-- and settles there with a small overshoot, taps twice, and a line rises next to it: double-click the header to
-- get the window back. Purposeful and short (one message, one motion, then gone), natural easing with a spring
-- settle, and staggered reveals (pointer, then text): the shape current UI motion takes.
--------------------------------------------------------------------------------

local hint

local function BuildHint()
	hint = CreateFrame("Frame", nil, window)
	hint:SetFrameLevel(window:GetFrameLevel() + 60)
	hint:SetSize(1, 1)
	hint.cursor = hint:CreateTexture(nil, "OVERLAY")
	hint.cursor:SetSize(22, 22)
	hint.cursor:SetTexture("Interface\\Cursor\\Point") -- the game's own pointer
	hint.cursor:SetPoint("TOPLEFT", hint, "CENTER", 0, 0)
	-- a soft ring in the accent colour that swells out from under the pointer as it appears, then is gone
	hint.ring = hint:CreateTexture(nil, "ARTWORK")
	hint.ring:SetSize(36, 36)
	hint.ring:SetPoint("CENTER", hint, "CENTER", 4, -4)
	local r, g, b = Style.Color("accent")
	hint.ring:SetColorTexture(r, g, b, 1)
	local ringMask = hint:CreateMaskTexture()
	ringMask:SetAtlas("CircleMask")
	ringMask:SetAllPoints(hint.ring)
	hint.ring:AddMaskTexture(ringMask)
	hint.ring:SetAlpha(0)
	hint.text = Style.Text(hint, 12, "text")
	hint.text:SetPoint("LEFT", hint.cursor, "RIGHT", 8, 10) -- level with the header's middle (the pointer hangs from it)
	hint.text:SetText("Double-click here to reset the window's size and position")
	hint.text:SetAlpha(0)
	hint:SetAlpha(0)
	hint:Hide()
end

function Panel.HideResizeHint()
	if not (hint and hint:IsShown()) then return end
	hint.run = (hint.run or 0) + 1
	Motion.FadeOut(hint, 0.25, 0, function() hint:Hide() end)
end

function Panel.ShowResizeHint()
	if not window then return end
	if not hint then BuildHint() end
	hint.run = (hint.run or 0) + 1
	local run = hint.run
	local header, grip = window.header, window.grip
	-- from a little below and right of the landing spot up onto the header, right of the title: a short, calm
	-- approach (from the far grip corner it flew in from too far, 2026-09-24)
	local toX, toY = math.floor(window:GetWidth() * 0.45), -HEADER / 2
	local fromX, fromY = toX + 90, toY - 70
	hint:ClearAllPoints()
	hint:SetPoint("CENTER", window, "TOPLEFT", fromX, fromY)
	hint.cursor:SetScale(0.6)
	hint.cursor:SetAlpha(0)
	hint.ring:SetAlpha(0)
	hint.text:SetAlpha(0)
	hint:SetAlpha(1)
	hint:Show()
	local function Alive() return hint.run == run and hint:IsShown() end
	-- 1. the pointer grows in from 60 % with a small overshoot while it fades up, and a soft ring swells out from
	-- under it and dissolves: a modern "appear" - scale, fade and a ripple, not just alpha
	Motion.Tween(0.45, 0, function(p)
		if not Alive() then return end
		hint.cursor:SetAlpha(math.min(1, p * 1.6))
		hint.cursor:SetScale(0.6 + 0.4 * p)
	end, nil, Motion.EaseOutBack)
	Motion.Tween(0.6, 0.05, function(p)
		if not Alive() then return end
		hint.ring:SetScale(0.4 + 1.3 * p)
		hint.ring:SetAlpha(0.45 * (1 - p))
	end)
	-- 2. glide diagonally up to the header: slower, plain ease-out, no bounce
	Motion.Tween(0.9, 0.3, function(p)
		if not Alive() then return end
		hint:SetPoint("CENTER", window, "TOPLEFT", fromX + (toX - fromX) * p, fromY + (toY - fromY) * p)
	end)
	-- 3. two taps: the pointer dips and the header's line brightens with each
	local function Tap(delay)
		Motion.Tween(0.14, delay, function(p)
			if not Alive() then return end
			local dip = math.sin(p * math.pi)
			hint.cursor:SetScale(1 - 0.14 * dip)
			if header.line then header.line:SetAlpha(1 - 0.5 * dip) end
		end)
	end
	Tap(1.25)
	Tap(1.47)
	-- 4. the line rises into place next to the pointer, holds, and everything fades
	Motion.Tween(0.3, 1.65, function(p)
		if not Alive() then return end
		hint.text:SetAlpha(p)
		hint.text:SetPoint("LEFT", hint.cursor, "RIGHT", 8, 10 - 8 * (1 - p))
	end)
	Motion.Tween(0.45, 5.4, function(p)
		if not Alive() then return end
		hint:SetAlpha(1 - p)
	end, function() if Alive() then hint:Hide() end end)
end

-- The options window away (out of combat; in a fight it stays: see Toggle). The setup's Run (2026-11-24, the user:
-- "...").
function Panel.Close()
	if window and window:IsShown() and not InCombatLockdown() then window:Hide() end
end

function Panel.Toggle()
	if not window then Build() end
	-- 2026-10-05: ADDON_ACTION_BLOCKED on SetShown in combat - something made the window protected (a secure frame
	-- under it or anchored to it). Never call it then: open or close after combat, and name the protected frames once
	-- so the cause can be found from a paste.
	-- 0.77.3 (the user, after a fight in move mode: "..."): in combat the
	-- window never opens or closes; it says so once and does it when the fight ends.
	if InCombatLockdown() then
		Panel.pendingToggle = not Panel.pendingToggle
		if window:IsProtected() and not Panel.protectedReported then
			Panel.protectedReported = true
			local found = {}
			local function Walk(frame, depth)
				if depth > 12 or #found >= 6 then return end
				for _, child in ipairs({ frame:GetChildren() }) do
					local ok, protected, explicit = pcall(child.IsProtected, child)
					if ok and (protected or explicit) then
						local okName, name = pcall(child.GetDebugName, child)
						found[#found + 1] = (okName and name or "?") .. (explicit and " (secure)" or "")
					end
					Walk(child, depth + 1)
				end
			end
			pcall(Walk, window, 0)
			ns.Print("opens after combat (the window is protected now: " .. (#found > 0 and table.concat(found, ", ") or "anchored to a secure frame") .. "). Please paste this line.")
		elseif Panel.pendingToggle and not Panel.combatSaid then
			Panel.combatSaid = true
			ns.Print("opens after combat.")
		end
		if not Panel.regenWatch then
			Panel.regenWatch = CreateFrame("Frame")
			Panel.regenWatch:SetScript("OnEvent", function(self)
				-- Once, for this toggle (plan 2026-10-12 Task 29: nothing listens after the fight it waited for).
				self:UnregisterEvent("PLAYER_REGEN_ENABLED")
				if Panel.pendingToggle and window then window:SetShown(not window:IsShown()) if window:IsShown() then window:SetAlpha(1) end end
				Panel.pendingToggle, Panel.combatSaid = false, false
			end)
		end
		Panel.regenWatch:RegisterEvent("PLAYER_REGEN_ENABLED")
		return
	end
	window:SetShown(not window:IsShown())
end

-- The nameplate samples were switched off from outside (/spookie test): the window's Test mode follows. Not when Panel
-- itself stops them (a page left, the window hidden, a fight) or they stop for a fight (reason "combat"): Test mode then
-- stays on, and Panel starts them again when the page shows after the fight.
function Panel.OnTestModeChanged(enabled, reason)
	if stoppingTests or reason == "combat" then return end
	if not enabled and testEnabled then Panel.SetTestMode(false) end
end
