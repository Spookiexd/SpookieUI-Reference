-- Tooltips > Items: calm item tooltips (the user, 2026-11-15, screenshots of a chat link: the link's tooltip in the middle
-- of the screen over the action bars, "Equipped" (a polearm) and "Equipped With" (a Skinning Knife from the bags) beside
-- it with the long "If you replace this item" block - "too much", "a skinning knife is not even a weapon", "they come on
-- different sides, then jump to the other side, then fly away and don't come back").
--
-- What the game did (Blizzard's, nothing of SpookieUI's; references/wow-ui-source-forever):
--   * alwaysCompareItems is "1" by default on Forever (references/live/launch/cvars.txt:599), and
--     TooltipUtil.ShouldDoItemComparison (TooltipUtil.lua:4) is that CVar or Shift, so every item tooltip compares.
--   * ItemRefTooltip opens at its XML place, BOTTOM 0 80 of UIParent (ItemRef.xml:5-8): over the action bars.
--   * Its comparisons run from its OnUpdate only after an OnEnter, and its OnLeave hides them (ItemRef.lua:351-388):
--     the mouse crossing the link's tooltip takes them away until it comes back.
--   * Their side: the link's tooltip has no left or right anchor type (SetItemRef, ItemRef.lua:21-24), and then
--     TooltipComparisonManager:AnchorShoppingTooltips (TooltipComparisonManager.lua:51-140) picks left when the space
--     on the right is smaller than on the left - for a tooltip centred on the screen the two are equal, so a pixel of
--     rounding decides, again on every 0.2 s refresh.
--
-- What this file does (one choice, Item comparison: Hold Shift / Always; and Item links above the chat):
--   * Hold Shift: the CVar goes to "0" through the game-settings backup (Modules/QoL/CVarBackup.lua, owner
--     "tooltips"; the player's own value comes back with Always or a Reset). Blizzard's comparison tooltips then show
--     only while Shift (the COMPAREITEMS modifier) is held - in the bags, on links, everywhere - by Blizzard's own code.
--   * Instead the item's own tooltip (GameTooltip, ItemRefTooltip) gets a short "If equipped" block: Blizzard's own
--     stat change lines (C_TooltipComparison.GetItemComparisonDelta, the lines of its comparison tooltip, in its
--     green and red) against what equipping the item really replaces - a two-hander against both hands but an
--     off-hand tool (Skinning Knife, fishing pole: weapon subclass Generic or Fishingpole), a main hand against what
--     is in the main hand (never paired with a bag item as Blizzard's "Equipped With" is), a ring or trinket against
--     the one it is better to replace. Only stats your spec uses (Character > Gear's weights, ns.Gear.Weights) plus
--     Stamina and Armor, and what the weights do not know (Attack Power vs Undead, procs); at most six lines.
--     Not built while Blizzard's comparison shows (Shift held as the tooltip is built, or Always); a link's tooltip,
--     which the game does not rebuild, keeps it beside Shift's comparisons. Not on an item you wear.
--   * Over SpookieUI's own windows the comparison follows the key too (0.99.526, report 20261215-071342: "..."): the game only asks again for a tooltip whose owner has
--     UpdateTooltip (GameTooltip_OnUpdate), as its bag buttons do. While an item's tooltip of ours is up, a key that
--     turns the comparison on or off builds it again ("The Shift key over our own windows", below).
--   * Links open above the chat (the dock's tabs; below the chat when the chat sits high): the link's tooltip (items,
--     quests, spells - every link ItemRefTooltip shows) is placed in a HookScript OnShow (as the tooltip backing does) -
--     a place clear of the action bars, at the left, so Blizzard's own side rule always puts Shift's comparisons on its
--     right. Dragged by the player (Blizzard lets it move), it stays where they put it for the session.
-- Nothing of Blizzard's is hooked by method or written into: one post-call (Tooltips.lua registers it), a HookScript and
-- SetPoint on ItemRefTooltip (not a protected frame), a CVar out of combat. Off: nothing built, hooked or registered.

local _, ns = ...

local IC = {}
ns.ItemCompare = IC

local Guard = ns.Guard("item compare")
local issecret = issecretvalue or function() return false end
local Plain = ns.Plain

local CVAR = "alwaysCompareItems"
local OWNER = "tooltips"
local MAX_LINES = 6
local HEADER = "If equipped"
local NOTHING = "No change that matters"
local GOLD = { 1, 0.82, 0 }      -- NORMAL_FONT_COLOR, Blizzard's header colour
local MUTED = { 0.6, 0.6, 0.6 }

local function DB() return ns.GetDB and ns.GetDB("tooltips") end

--------------------------------------------------------------------------------
-- The game setting
--------------------------------------------------------------------------------

-- Hold Shift: ours ("0"); Always: the player's value back. Touched only when there is something to do, so Always
-- (Off's value) never writes anything. (A player who turns the game's comparison back on - the gamepad bag menu - sets
-- the client's default "1", which CVarBackup reads as a client reset and writes ours again: the choice lives here.)
function IC.ApplySetting(db)
	local CV = ns.CVarBackup
	if not (db and CV and CV.Reconcile and CV.Store) then return end
	local held = type(CV.Store()[CVAR]) == "table" and CV.Store()[CVAR].owner == OWNER
	if db.compare ~= "shift" and not held then return end
	local wanted = {}
	if db.compare == "shift" then wanted[CVAR] = "0" end
	CV.Reconcile(OWNER, wanted)
end

--------------------------------------------------------------------------------
-- Reading Blizzard's stat change lines
--------------------------------------------------------------------------------

-- A delta line without its colour codes: sign, value (a number), percent?, label - or nil when it reads otherwise.
local function Parse(line)
	local bare = line:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", ""):gsub("^%s+", "")
	local sign, number, percent, label = bare:match("^([%+%-])%s*([%d%.,]+)(%%?)%s+(.-)%s*$")
	if not sign then return nil end
	local value = tonumber((number:gsub(",", "")))
	if not value then return nil end
	if sign == "-" then value = -value end
	return value, percent == "%", label
end
IC.Parse = Parse

-- Stat labels as the game writes them (global name, English fallback) -> what this file weighs them as.
local LABELS = {
	{ "ITEM_MOD_STRENGTH_SHORT", "Strength", "Strength" }, { "ITEM_MOD_AGILITY_SHORT", "Agility", "Agility" },
	{ "ITEM_MOD_STAMINA_SHORT", "Stamina", "Stamina" }, { "ITEM_MOD_INTELLECT_SHORT", "Intellect", "Intellect" },
	{ "ITEM_MOD_SPIRIT_SHORT", "Spirit", "Spirit" },
	{ "ITEM_MOD_ATTACK_POWER_SHORT", "Attack Power", "AttackPower" },
	{ "ITEM_MOD_MELEE_ATTACK_POWER_SHORT", "Melee Attack Power", "AttackPower" },
	{ "ITEM_MOD_RANGED_ATTACK_POWER_SHORT", "Ranged Attack Power", "RangedAttackPower" },
	{ "ITEM_MOD_FERAL_ATTACK_POWER_SHORT", "Attack Power In Forms", "FeralAttackPower" },
	{ "ITEM_MOD_SPELL_POWER_SHORT", "Spell Power", "SpellPower" },
	{ "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "Spell Damage", "SpellDamage" },
	{ "ITEM_MOD_SPELL_HEALING_DONE_SHORT", "Spell Healing", "Healing" },
	{ "ITEM_MOD_MANA_REGENERATION_SHORT", "Mana Regeneration per 5 sec", "MP5" },
	{ "ITEM_MOD_POWER_REGEN0_SHORT", "Mana Per 5 Sec.", "MP5" },
	{ "RESISTANCE0_NAME", "Armor", "Armor" }, { "ITEM_MOD_EXTRA_ARMOR_SHORT", "Bonus Armor", "Armor" },
	{ "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT", "Defense", "Defense" },
	{ "ITEM_MOD_BLOCK_VALUE_SHORT", "Block Value", "BlockValue" },
	{ "RESISTANCE1_NAME", "Holy Resistance", "HolyResistance" }, { "RESISTANCE2_NAME", "Fire Resistance", "FireResistance" },
	{ "RESISTANCE3_NAME", "Nature Resistance", "NatureResistance" }, { "RESISTANCE4_NAME", "Frost Resistance", "FrostResistance" },
	{ "RESISTANCE5_NAME", "Shadow Resistance", "ShadowResistance" }, { "RESISTANCE6_NAME", "Arcane Resistance", "ArcaneResistance" },
	{ "ITEM_MOD_DAMAGE_PER_SECOND_SHORT", "damage per second", "DPS" },
	{ "TOOLTIP_COMPARISON_STAT_HIT_PERCENT", "Hit Chance", "Hit%" },
	{ "TOOLTIP_COMPARISON_STAT_CRIT_PERCENT", "Critical Strike Chance", "Crit%" },
	{ "TOOLTIP_COMPARISON_STAT_HASTE_PCT", "Casting and Attack Speed", "Haste%" },
	{ "TOOLTIP_COMPARISON_STAT_DODGE_PCT", "Chance to Dodge", "Dodge" },
	{ "TOOLTIP_COMPARISON_STAT_PARRY_PCT", "Chance to Parry", "Parry" },
	{ "TOOLTIP_COMPARISON_STAT_BLOCK_CHANCE", "Block Chance", "Block" },
	{ "ITEM_MOD_HIT_RATING_SHORT", "Hit", "HIT_RATING" }, { "ITEM_MOD_CRIT_RATING_SHORT", "Critical Strike", "CRIT_RATING" },
	{ "ITEM_MOD_HASTE_RATING_SHORT", "Haste", "HASTE_RATING" },
}
local RESIST = { HolyResistance = true, FireResistance = true, NatureResistance = true, FrostResistance = true,
	ShadowResistance = true, ArcaneResistance = true }
-- Kept whatever the weights say: what keeps you alive while levelling.
local ALWAYS = { Stamina = true, Armor = true }

local byLabel
local function Stat(label)
	if not byLabel then
		byLabel = {}
		for _, entry in ipairs(LABELS) do
			local text = rawget(_G, entry[1])
			text = type(text) == "string" and not issecret(text) and text or entry[2]
			byLabel[text:lower()] = entry[3]
			byLabel[entry[2]:lower()] = byLabel[entry[2]:lower()] or entry[3]
		end
	end
	return label and byLabel[label:lower()] or nil
end

local CASTER = { CASTER = true, HEALER = true }
local DPS_WEIGHT = { INVTYPE_RANGED = "RangedDps", INVTYPE_RANGEDRIGHT = "RangedDps", INVTYPE_THROWN = "RangedDps",
	INVTYPE_WEAPONOFFHAND = "OffHandDps" }

-- A stat's worth per point for your spec, or nil when the weights do not know it.
local function Weight(stat, value, weights, role, equipLoc)
	if stat == "DPS" then return weights[DPS_WEIGHT[equipLoc or ""] or "MainHandDps"] or 0 end
	if stat == "Hit%" then return weights[CASTER[role] and "SpellHit" or "MeleeHit"] or 0 end
	if stat == "Crit%" then return weights[CASTER[role] and "SpellCrit" or "MeleeCrit"] or 0 end
	if stat == "Haste%" then
		return weights[role == "RANGED" and "RangedSpeedMultiplier" or CASTER[role] and "SpellHaste" or "MeleeSpeedMultiplier"] or 0
	end
	if stat == "SpellDamage" then return role == "HEALER" and 0 or (weights.SpellPower or 0) end
	if stat == "Healing" then return role == "HEALER" and (weights.SpellPower or 0) or 0 end
	if stat == "HIT_RATING" or stat == "CRIT_RATING" or stat == "HASTE_RATING" then
		local name = stat == "HIT_RATING" and (CASTER[role] and "SpellHit" or "MeleeHit")
			or stat == "CRIT_RATING" and (CASTER[role] and "SpellCrit" or "MeleeCrit")
			or (role == "RANGED" and "RangedSpeedMultiplier" or CASTER[role] and "SpellHaste" or "MeleeSpeedMultiplier")
		local w = weights[name] or 0
		if w == 0 or value == 0 then return 0 end
		local pct = ns.Gear and ns.Gear.Percent and ns.Gear.Percent(stat, math.abs(value), role) or math.abs(value) / 14
		return w * pct / math.abs(value)
	end
	return weights[stat] or 0
end

-- The lines worth showing, in Blizzard's order, at most MAX_LINES; and the weighed sum (nil without weights).
-- weights nil: everything but resistances.
function IC.Pick(lines, weights, role, equipLoc)
	local rows = {}
	local score = weights and 0 or nil
	for index, line in ipairs(lines) do
		local value, _, label = Parse(line)
		local stat = value and Stat(label)
		local rank -- 1: weighed, 2: always kept, 3: the weights do not know it; nil: dropped
		local impact = 0
		if stat and weights then
			local w = Weight(stat, value, weights, role, equipLoc)
			if w > 0 then
				rank, impact = 1, math.abs(value * w)
				score = score + value * w
			elseif ALWAYS[stat] then
				rank = 2
			end
		elseif stat then
			if not RESIST[stat] then rank = 2 end
		else
			rank = 3
		end
		if rank then rows[#rows + 1] = { index = index, line = line, rank = rank, impact = impact } end
	end
	if #rows > MAX_LINES then
		table.sort(rows, function(a, b)
			if a.rank ~= b.rank then return a.rank < b.rank end
			if a.impact ~= b.impact then return a.impact > b.impact end
			return a.index < b.index
		end)
		for i = #rows, MAX_LINES + 1, -1 do rows[i] = nil end
		table.sort(rows, function(a, b) return a.index < b.index end)
	end
	local out = {}
	for i, row in ipairs(rows) do out[i] = row.line end
	return out, score
end

--------------------------------------------------------------------------------
-- What equipping the item replaces
--------------------------------------------------------------------------------

local GENERIC = (Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Generic) or 14
local FISHING = (Enum and Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole) or 20
local WEAPON = (Enum and Enum.ItemClass and Enum.ItemClass.Weapon) or 2
local METHOD = (Enum and Enum.TooltipComparisonMethod) or {}
local BOTH_HANDS = METHOD.WithBothHands or 1
local SINGLE = METHOD.Single or 0

local function Ref(item) -- a comparison item's link or GUID, as the item APIs take it
	if type(item) ~= "table" then return nil end
	local link = Plain(item.hyperlink, "string")
	if link and link ~= "" then return link end
	local guid = Plain(item.guid, "string")
	if guid and C_Item.GetItemLinkByGUID then
		local ok, found = pcall(C_Item.GetItemLinkByGUID, guid)
		found = ok and Plain(found, "string") or nil
		if found then return found end
	end
	return nil
end

-- An off hand that is a tool, not gear: a Skinning Knife, a Mining Pick, a fishing pole.
local function Tool(item)
	local ref = Ref(item)
	if not ref then return false end
	local ok, _, _, _, _, _, classID, subclassID = pcall(C_Item.GetItemInfoInstant, ref)
	if not ok then return false end
	classID, subclassID = Plain(classID, "number"), Plain(subclassID, "number")
	return classID == WEAPON and (subclassID == GENERIC or subclassID == FISHING)
end

local function Name(item)
	local ref = Ref(item)
	if not ref then return nil end
	local ok, name = pcall(C_Item.GetItemNameByID, ref)
	name = ok and Plain(name, "string") or nil
	if not name or name == "" then return nil end
	local okQ, quality = pcall(C_Item.GetItemQualityByID, ref)
	quality = okQ and Plain(quality, "number") or nil
	local color = quality and ColorManager and ColorManager.GetColorDataForItemQuality and ColorManager.GetColorDataForItemQuality(quality)
	local hex = color and color.color and color.color.GenerateHexColor and color.color:GenerateHexColor()
	if type(hex) == "string" then return "|c" .. hex .. name .. "|r" end
	return name
end

local function Delta(item, against, paired)
	local ok, lines = pcall(C_TooltipComparison.GetItemComparisonDelta, item, against, paired, false)
	if not ok or type(lines) ~= "table" then return nil end
	local out = {}
	for _, line in ipairs(lines) do
		if type(line) == "string" and not issecret(line) then out[#out + 1] = line end
	end
	return out
end

-- The block for an item: { right = the replaced item's name, lines }, or nil when there is nothing to compare (nothing
-- worn there, the same item, not loaded yet). The second value is true when the game answered (an answer to keep).
function IC.Block(item, equipLoc)
	if not (C_TooltipComparison and C_TooltipComparison.GetItemComparisonInfo and C_TooltipComparison.GetItemComparisonDelta) then return nil end
	local ok, info = pcall(C_TooltipComparison.GetItemComparisonInfo, item)
	if not ok or type(info) ~= "table" or type(info.item) ~= "table" then return nil end
	local weights, role
	if ns.Gear and ns.Gear.Weights then
		local okW, w, r = pcall(ns.Gear.Weights)
		if okW and type(w) == "table" then weights, role = w, r end
	end
	local method = Plain(info.method, "number") or SINGLE
	local extra = type(info.additionalItems) == "table" and info.additionalItems or {}
	-- The candidates: what it would replace. A two-hander against both hands (an off-hand tool left out); a ring,
	-- trinket or one-hander against each place it can go; anything paired with a bag item against the worn one alone.
	local candidates = {}
	if method == BOTH_HANDS and extra[1] and not Tool(extra[1]) then
		local main, off = Name(info.item), Name(extra[1])
		candidates[1] = { against = info.item, paired = extra[1], label = main and off and (main .. " + " .. off) or nil, both = true }
	else
		candidates[1] = { against = info.item }
		if method == SINGLE then
			for _, other in ipairs(extra) do candidates[#candidates + 1] = { against = other } end
		end
	end
	local best
	for _, c in ipairs(candidates) do
		local raw = Delta(item, c.against, c.paired)
		if raw and #raw > 0 then
			local lines, score = IC.Pick(raw, weights, role, equipLoc)
			c.lines, c.score = lines, score
			-- the one it is better to replace: the highest worth for you; the game's first pick without weights
			if not best or (score and best.score and score > best.score) then best = c end
		end
	end
	-- No lines at all: the same item, or the game has not loaded one of the two yet - asked again, never kept.
	if not best then return nil, false end
	local right = best.label or (not best.both and Name(best.against)) or nil
	return { right = right, lines = best.lines }, right ~= nil -- a name still loading: shown, not kept
end

--------------------------------------------------------------------------------
-- The post-call
--------------------------------------------------------------------------------

local cache = ns.TooltipLines.New()
-- A kept block lives at most KEEP seconds (a refresh 5 times a second reads it): what you wear, your level and your
-- talents may change meanwhile, and listening to their events would cost while nothing is hovered (Off = free).
local KEEP = 2
local function Stamp()
	local now = Plain(GetTime(), "number") or 0
	return math.floor(now / KEEP)
end

-- Blizzard's full comparison shows right now (Shift held): ours would only repeat it.
local function Comparing(tooltip)
	local util = rawget(_G, "TooltipUtil")
	if type(util) == "table" and type(util.ShouldDoItemComparison) == "function" then
		local ok, yes = pcall(util.ShouldDoItemComparison, tooltip)
		return ok and yes == true
	end
	return false
end

--------------------------------------------------------------------------------
-- The Shift key over our own windows
--------------------------------------------------------------------------------

local ours = setmetatable({}, { __mode = "k" }) -- a tooltip's owner -> it is a SpookieUI frame that nothing refreshes
local shiftWatch = CreateFrame("Frame")
local watched, shownComparing -- the owner whose item is up, and whether the comparison stood beside it when it was built
local hideHooked

local function Ours(owner)
	if type(owner) ~= "table" then return false end
	local known = ours[owner]
	if known == nil then
		local ok, source = pcall(function() return not owner:IsForbidden() and not owner.UpdateTooltip and owner:GetSourceLocation() end)
		source = ok and Plain(source, "string") or nil
		known = source ~= nil and source:find("SpookieUI", 1, true) ~= nil
		ours[owner] = known
	end
	return known
end

IC.Ours = Ours -- Disenchant.lua: these answer Shift here

local function Unwatch()
	watched = nil
	shiftWatch:UnregisterEvent("MODIFIER_STATE_CHANGED")
end

-- The item's tooltip is being built: the key is listened to while it stands.
local function Watch(tooltip)
	local owner = tooltip:GetOwner()
	if not Ours(owner) then if watched then Unwatch() end return end
	watched, shownComparing = owner, Comparing(tooltip)
	if not hideHooked then
		hideHooked = true
		GameTooltip:HookScript("OnHide", function() if watched then Unwatch() end end)
	end
	shiftWatch:RegisterEvent("MODIFIER_STATE_CHANGED")
end

-- The pointer on the owner itself: its OnEnter builds the whole tooltip again, with our own lines. Otherwise (the owner
-- stands in for a smaller part under the pointer) only Blizzard's comparison comes or goes.
shiftWatch:SetScript("OnEvent", Guard(function()
	local owner = GameTooltip:IsShown() and GameTooltip:GetOwner() or nil
	if not watched or owner ~= watched then Unwatch() return end
	local now = Comparing(GameTooltip)
	if now == shownComparing then return end
	shownComparing = now
	local enter = owner:IsMouseMotionFocus() and owner:GetScript("OnEnter")
	if enter then enter(owner, true) return end
	if now then
		if GameTooltip_ShowCompareItem then GameTooltip_ShowCompareItem(GameTooltip) end
	elseif TooltipComparisonManager and TooltipComparisonManager.Clear then
		TooltipComparisonManager:Clear(GameTooltip)
	end
end))
IC.Watched = function() return watched, shiftWatch:IsEventRegistered("MODIFIER_STATE_CHANGED") end -- (the harness)

local function OnItem(tooltip, data)
	if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
	if tooltip:IsForbidden() then return end
	local db = DB()
	if not (db and db.compare == "shift") or type(data) ~= "table" then return end
	if tooltip == GameTooltip then Watch(tooltip) end
	if Comparing(tooltip) then return end
	local guid, link = Plain(data.guid, "string"), Plain(data.hyperlink, "string")
	-- an item you wear (the Character frame): it replaces nothing
	if guid and C_Item.GetItemLocation then
		local ok, where = pcall(C_Item.GetItemLocation, guid)
		if ok and type(where) == "table" and type(where.IsEquipmentSlot) == "function" then
			local okSlot, worn = pcall(where.IsEquipmentSlot, where)
			if okSlot and worn == true then return end
		end
	end
	local key = guid or (link ~= "" and link) or nil
	if not key then return end
	local item = guid and { guid = guid, overrideItemLevel = Plain(data.overrideItemLevel, "number") }
		or { hyperlink = link, overrideItemLevel = Plain(data.overrideItemLevel, "number") }
	local stamp = Stamp()
	local record = cache:Get(key, stamp)
	if not record then
		local id = Plain(data.id, "number")
		local equipLoc
		if id then
			local ok, _, _, _, loc = pcall(C_Item.GetItemInfoInstant, id)
			equipLoc = ok and Plain(loc, "string") or nil
		end
		if not equipLoc or equipLoc == "" or equipLoc == "INVTYPE_NON_EQUIP_IGNORE" or equipLoc == "INVTYPE_BAG"
			or equipLoc == "INVTYPE_AMMO" or equipLoc == "INVTYPE_QUIVER" then
			record = cache:Start(key, stamp) -- not gear: nothing, kept
		else
			local block, answered = IC.Block(item, equipLoc)
			-- no answer may be an item still loading (or a name not loaded): not kept, asked again on the next refresh
			record = cache:Start(answered and key or nil, stamp)
			if block then
				record:AddDoubleLine(HEADER, block.right or "", GOLD[1], GOLD[2], GOLD[3], MUTED[1], MUTED[2], MUTED[3])
				if #block.lines == 0 then record:AddLine(NOTHING, MUTED[1], MUTED[2], MUTED[3]) end
				for _, line in ipairs(block.lines) do record:AddLine(line, 1, 1, 1) end
			end
		end
	end
	ns.TooltipLines.Show(tooltip, record)
end
IC.OnItem = Guard(OnItem)

--------------------------------------------------------------------------------
-- Item links above the chat
--------------------------------------------------------------------------------

local LINK_GAP = 4
local placed -- we moved ItemRefTooltip: Off puts it back at its XML place
local linkHooked
local dragged -- the player dragged the link's tooltip (it is movable): their place stands for the session
local lastLink -- the setting at the last Refresh: an open tooltip moves only when it changes

local function ChatAnchor()
	for _, name in ipairs({ "GeneralDockManager", "ChatFrame1" }) do
		local frame = rawget(_G, name)
		if type(frame) == "table" and frame.IsShown and frame:IsShown() then
			local top = frame.GetTop and Plain(frame:GetTop(), "number")
			if top then return frame, top end
		end
	end
	return nil
end

function IC.PlaceLink(tip)
	tip = tip or rawget(_G, "ItemRefTooltip")
	local db = DB()
	if type(tip) ~= "table" or tip:IsForbidden() then return end
	if not (db and db.linkAboveChat) then
		if placed then
			placed = nil
			tip:ClearAllPoints()
			tip:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 80) -- ItemRef.xml's own place
		end
		return
	end
	-- After the way back to Blizzard's place (review 0.99.118): a drag made while the setting was on stands only
	-- while it is on.
	if dragged then return end
	local anchor, top = ChatAnchor()
	if not anchor then return end -- no chat on screen: Blizzard's place stands
	tip:ClearAllPoints()
	local height = Plain(UIParent:GetHeight(), "number") or 768
	if top > height * 0.6 then
		-- a chat high on the screen: under it, clear of its edit box
		local chat = rawget(_G, "ChatFrame1") or anchor
		tip:SetPoint("TOPLEFT", chat, "BOTTOMLEFT", 0, -(LINK_GAP + 32))
	else
		tip:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, LINK_GAP)
	end
	placed = true
end

local function HookLink()
	if linkHooked then return end
	local tip = rawget(_G, "ItemRefTooltip")
	if type(tip) ~= "table" or not tip.HookScript then return end
	linkHooked = true
	tip:HookScript("OnShow", Guard(function(self) IC.PlaceLink(self) end))
	-- Only while the setting is on (review 0.99.118): a drag with it off is the player's own, Blizzard's business.
	tip:HookScript("OnDragStop", function()
		local db = DB()
		if db and db.linkAboveChat then dragged = true end
	end)
end

--------------------------------------------------------------------------------

-- Tooltips.lua's Refresh: the setting and the link hook. The item post-call itself is registered by
-- Tooltips.lua with its others (it stays until /reload and checks the setting).
function IC.Refresh(db)
	IC.ApplySetting(db)
	if not (db and db.compare == "shift") then cache:Clear() end
	if db and db.linkAboveChat then HookLink() end
	local on = db ~= nil and db.linkAboveChat and true or false
	if on == lastLink then return end
	lastLink = on
	local tip = rawget(_G, "ItemRefTooltip")
	if (linkHooked or placed) and type(tip) == "table" and tip.IsShown and tip:IsShown() then IC.PlaceLink(tip) end
end

-- For the harness.
function IC.Forget() cache:Clear() dragged = nil end
