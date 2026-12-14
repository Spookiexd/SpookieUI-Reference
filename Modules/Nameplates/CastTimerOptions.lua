-- Options page "Enemy plates > Cast bar": the schema the panel renders. Its preview is the page's shared strip
-- (EnemyPreview.lua, menu v3 Task 8); this page's own sample-cast strip, drawn nowhere since, went in Task 18.

local _, ns = ...

local Style = ns.Style

local POSITIONS = {
	{ value = "inside_left", label = "Inside, left" },
	{ value = "inside_center", label = "Inside, center" },
	{ value = "inside_right", label = "Inside, right" },
	{ value = "outside_left", label = "Outside, left" },
	{ value = "outside_right", label = "Outside, right" },
	{ value = "above_left", label = "Above, left" },
	{ value = "above_center", label = "Above, center" },
	{ value = "above_right", label = "Above, right" },
	{ value = "below_left", label = "Below, left" },
	{ value = "below_center", label = "Below, center" },
	{ value = "below_right", label = "Below, right" },
}

-- The box can only follow the cast bar's height when it sits beside or inside the bar.
local function HeightIsCustom(db)
	return not db.boxMatchHeight or db.position:find("^above") ~= nil or db.position:find("^below") ~= nil
end

-- Test mode on Enemy plates > Cast bar (menu v3, Data/Menu.lua TEST): the sample casts on the plates in sight, and
-- tests.preview, the shared strip's looping cast scene, given by EnemyPreview.lua (it holds the scenes).
ns.modules.castTimer.test = ns.TestMode.test

local function OwnCastTexture(db)
	return db.castTexture ~= Style.BLIZZARD_TEXTURE
end

-- Spell icon size: 0 is saved for Blizzard's own size, which the slider shows as its number. Dragging back onto
-- that number saves 0 again, so the in-bar icon goes back to being Blizzard's own.
local function IconSizeShown()
	local size = ns.GetDB("castTimer").iconSize
	if not size or size == 0 then return ns.CastTimer.BlizzardIconSize() end
	return size
end

local function SetIconSize(value)
	ns.SetOption("castTimer", "iconSize", value == ns.CastTimer.BlizzardIconSize() and 0 or value)
end

local function IconInBar(db)
	return db.iconPlacement == "bar"
end

local function IconShown(db)
	return db.iconPlacement ~= "hidden"
end

-- Rows the timer alone draws (its text, our icon, the number): greyed while the page's switch is off, when Blizzard's
-- bar shows its own text and icon. Fill and background are drawn with the switch off too (Appearance.lua), and the
-- target name is Blizzard's own setting.
local function TimerOn(db) return db.enabled and true or false end
local function NeedsTimer(option)
	local inner = option.enabledIf
	option.enabledIf = inner and function(db) return TimerOn(db) and inner(db) and true or false end or TimerOn
	for _, extra in ipairs(option.with or {}) do
		if extra.enabledIf then NeedsTimer(extra) end -- one without its own follows the row's
	end
	return option
end
local function TimerSection(section)
	for _, option in ipairs(section.options) do NeedsTimer(option) end
	return section
end

ns.modules.castTimer.page = {
	switchLabel = "Cast timer", -- the page's On/Off is the timer's alone
	offDetail = "fill and background still apply; text, icon and timer are Blizzard's",
	overlay = ns.CastTimerStyles.overlay, -- the style chooser, until a style has been picked or skipped
	titleButton = { label = "Choose a style...", onClick = function() ns.Panel.OpenOverlay("castTimer") end },
	-- One subject per tab: the bar, its one line of text (spell, target and number share a font), the timer.
	tabs = {
		{ title = "Bar", sections = {
			{ title = "Fill", rows = {
				{ "castTexture" },
				{ "castColor", "castDoneColor" },
				{ "castInterruptedColor", "castShieldColor" },
			}, options = {
				{ key = "castTexture", label = "Texture", type = "select", width = 170, choices = Style.GetTextures, tip = "Default keeps Blizzard's art, which has its colors built in: yellow while casting, green when finished, red when interrupted, grey when it cannot be interrupted. Pick any other texture to choose those four colors yourself." },
				{ key = "castColor", label = "Casting", type = "color", enabledIf = OwnCastTexture, hint = "Blizzard's own with Default" },
				{ key = "castDoneColor", label = "Finished", type = "color", enabledIf = OwnCastTexture, hint = "Blizzard's own with Default" },
				{ key = "castInterruptedColor", label = "Interrupted", type = "color", enabledIf = OwnCastTexture, hint = "Blizzard's own with Default" },
				{ key = "castShieldColor", label = "Cannot be interrupted", type = "color", enabledIf = OwnCastTexture, hint = "Blizzard's own with Default" },
			} },
			{ title = "Background", options = {
				{ key = "castBackgroundTexture", label = "Texture", type = "select", width = 170, choices = Style.GetTextures,
					tip = "Default is Blizzard's own background art. Color is a tint on the texture: white leaves it as it is.",
					with = {
						{ key = "castBackground", label = "Color", type = "color" },
						{ key = "castBackgroundOpacity", label = "Opacity", type = "slider", min = 0, max = 100, step = 5, unit = "%" },
					} },
			} },
			-- Size and offsets ship as one set: the icon's place in one row (options v3).
			TimerSection({ title = "Spell icon", rows = {
				{ "iconPlacement" },
				{ "iconSize" },
			}, options = {
				{ key = "iconPlacement", label = "Position", type = "choice", choices = {
					{ value = "bar", label = "In the bar" }, { value = "left", label = "Left of the plate" }, { value = "hidden", label = "Hidden" } },
					tip = "Left of the plate: as tall as the health and cast bars together." },
				{ key = "iconSize", label = "Size", type = "slider", min = 6, max = 30, step = 1, get = IconSizeShown, set = SetIconSize,
					enabledIf = IconInBar, hint = "in the bar only", tip = "Starts at Blizzard's size. The icon left of the plate sizes itself.",
					with = {
						{ key = "iconOffsetX", label = "X offset", type = "slider", min = -20, max = 20, step = 1, enabledIf = IconShown },
						{ key = "iconOffsetY", label = "Y offset", type = "slider", min = -20, max = 20, step = 1, enabledIf = IconShown },
					} },
			} }),
		} },
		-- castbar v3 (docs/mockups/castbar-v3.html): one line inside the bar, "spell » target ... number", in one font.
		{ title = "Text", sections = {
			{ title = "Text", rows = {
				{ "textFont" },
				{ "textEdge" },
				{ "Target name" },
			}, options = {
				NeedsTimer({ key = "textFont", label = "Font", type = "select", width = 150, choices = Style.GetFonts,
					tip = "The spell name, its target and the timer share this font. Blizzard's is Friz Quadrata 10.",
					with = {
						{ key = "textSize", label = "Size", type = "slider", min = 6, max = 20, step = 0.5 },
					} }),
				NeedsTimer({ key = "textEdge", label = "Edge", type = "choice", choices = {
					{ value = "outline", label = "Outline" }, { value = "shadow", label = "Shadow" }, { value = "none", label = "None" } },
					tip = "Outline: Blizzard's thin outline. Shadow: a black shadow, no outline." }),
				-- Blizzard's own "show spell target name" setting, the same one Nameplates > General shows.
				{ label = "Target name", type = "choice", gameSetting = true, note = "Game setting", choices = {
					{ value = "after", label = "After the spell" }, { value = "off", label = "Off" } },
					tip = "The cast's target after the spell name: YOU in red, your pet in green, players in their class color.",
					get = function() return ns.BlizzardCastBar.Get("SpellTarget") and "after" or "off" end,
					set = function(value) ns.BlizzardCastBar.Set("SpellTarget", value == "after") end,
					reset = function() ns.BlizzardCastBar.Set("SpellTarget", true) end },
			} },
		} },
		{ title = "Cast timer", sections = {
			{ title = "General", options = {
				{ key = "enabled", label = "Show remaining cast time", type = "check" },
				{ key = "showOn", label = "Show on", type = "choice", dependsOn = "enabled", choices = {
					{ value = "enemies", label = "Enemy" }, { value = "friendly", label = "Friendly" }, { value = "all", label = "All" } },
					tip = "Which cast bars get the timer. The Text tab's look and the spell icon apply where the timer shows." },
				{ key = "testModeStays", label = "Keep test mode on when closed", type = "check" },
			} },
			TimerSection({ title = "Format", rows = {
				{ "decimals", "suffix" },
				{ "thresholdEnabled", "thresholdSeconds" },
				{ "rounding" },
				{ "channelsCountUp", "endWord" },
				{ "showTotal", "separator" },
			}, options = {
				{ key = "decimals", label = "Decimals", type = "choice", choices = {
					{ value = 0, label = "0" }, { value = 1, label = "1" }, { value = 2, label = "2" } } },
				{ key = "suffix", label = 'Add "s" after the number', type = "check" },
				{ key = "thresholdEnabled", label = "Decimals only near the end", type = "check" },
				{ key = "thresholdSeconds", label = "Whole seconds above", type = "slider", min = 1, max = 10, step = 1, dependsOn = "thresholdEnabled" },
				{ key = "rounding", label = "Round whole seconds", type = "choice", dependsOn = "thresholdEnabled", choices = {
					{ value = "up", label = "Up" }, { value = "nearest", label = "Nearest" } } },
				{ key = "channelsCountUp", label = "Channeled spells count up", type = "check" },
				{ key = "endWord", label = "A word when the cast ends", type = "check", tip = "Instead of \"0\" while the bar fades: \"Success\" in green or \"Canceled\" in grey in the number's place. An interrupt replaces the spell name and target with \"Interrupted\" and who did it, in their class color (without the spell name: \"Interrupted\" in the number's place). An end that cannot be told for sure gets no word." },
				{ key = "showTotal", label = "Show total cast time", type = "check" },
				{ key = "separator", label = "Separator", type = "choice", dependsOn = "showTotal", hint = "with the total shown", choices = {
					{ value = " / ", label = "/" }, { value = " - ", label = "-" }, { value = " || ", label = "||" } } },
			} }),
			TimerSection({ title = "Color", rows = {
				{ "textColor", "lowColorEnabled" },
				{ "lowColorSeconds" },
			}, options = {
				{ key = "textColor", label = "Text color", type = "color" },
				{ key = "lowColorEnabled", label = "Different color near the end", type = "check" },
				{ key = "lowColorSeconds", label = "Below seconds", type = "slider", min = 0.5, max = 5, step = 0.5, dependsOn = "lowColorEnabled",
					with = {
						{ key = "lowColor", label = "Color", type = "color", dependsOn = "lowColorEnabled" },
						{ key = "lowColorGradual", label = "Fade between the colors", type = "check", dependsOn = "lowColorEnabled" },
					} },
			} }),
			-- The number's font, size and edge are the Text tab's.
			TimerSection({ title = "Number", rows = {
				{ "align", "textInset" },
			}, options = {
				{ key = "align", label = "Align in the box", type = "choice", choices = {
					{ value = "LEFT", label = "Left" }, { value = "CENTER", label = "Center" }, { value = "RIGHT", label = "Right" } },
					tip = "Without a box the number is aligned in a 20-unit column. Its font is the Text tab's." },
				{ key = "textInset", label = "Inset from the end", type = "slider", min = 0, max = 20, step = 1, tip = "How far the number stays from the bar's or box's end, so nothing is cut off by the border. 4 by default." },
			} }),
			TimerSection({ title = "Box behind the number", rows = {
				{ "boxEnabled", "boxWidth" },
				{ "boxColor" },
			}, options = {
				{ key = "boxEnabled", label = "Show box", type = "check" },
				{ key = "boxWidth", label = "Width", type = "slider", min = 16, max = 80, step = 1, dependsOn = "boxEnabled" },
				{ key = "boxColor", label = "Color", type = "color", dependsOn = "boxEnabled",
					with = {
						{ key = "boxOpacity", label = "Opacity", type = "slider", min = 0, max = 100, step = 5, unit = "%", dependsOn = "boxEnabled" },
						{ key = "boxBorder", label = "Border", type = "check", dependsOn = "boxEnabled" },
						{ key = "boxBorderColor", label = "Border color", type = "color", dependsOn = "boxEnabled", enabledIf = function(db) return db.boxBorder and true or false end },
					} },
			} }),
			-- Height and position in one section (options v3).
			TimerSection({ title = "Height and position", rows = {
				{ "boxMatchHeight", "boxHeight" },
				{ "scaleWithPlate" },
				{ "position" },
				{ "offsetX", "offsetY" },
			}, options = {
				{ key = "boxMatchHeight", label = "Same as the cast bar", type = "check",
					enabledIf = function(db) return not (db.position:find("^above") or db.position:find("^below")) end },
				{ key = "boxHeight", label = "Height", type = "slider", min = 8, max = 30, step = 1, enabledIf = HeightIsCustom, hint = "follows the cast bar" },
				{ key = "scaleWithPlate", label = "Follow the nameplate size setting", type = "check" },
				{ key = "position", label = "Position", type = "select", width = 160, choices = POSITIONS },
				{ key = "offsetX", label = "X offset", type = "slider", min = -50, max = 50, step = 1 },
				{ key = "offsetY", label = "Y offset", type = "slider", min = -50, max = 50, step = 1 },
			} }),
		} },
	},
}
