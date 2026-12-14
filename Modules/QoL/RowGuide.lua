-- The alert rows' guide (0.77.4, the user: "..."): a click on a
-- row sends the arrow on a detour to the nearest NPC that solves it, the way the Restock row does (RestockLevel.lua
-- RL.Detour): Nav.Detour to the nearest suitable NPC of your side by the route planner's quick estimate (the tooltip)
-- or its searches (the click), held at the NPC, and the target before it back once that NPC's window closes.
--   durability  Low durability / Broken gear -> the nearest repair NPC (Data/POI.lua repair)
--   ammo        Low ammunition -> the nearest vendor of the worn weapon's kind (bullets for a gun, arrows for a bow or
--               crossbow), and of the matching quiver or ammo pouch while the one worn does not fit (AmmoUpgrade.lua)
--   bags        N bag slots free -> the nearest vendor of any kind (to sell); the tooltip says what counts
--   food        No food buff -> an innkeeper or a food vendor (the click area is the text: the icon is the
--               consumables' secure flyout, Consumables.lua)
--   talents     Talent points -> opens the talents: the player's own click on the Talents micro button, through our
--               secure layer over the row (Widgets.MicroLayer, 0.80.0; opening them from addon code taints the action
--               bars - confirmed by another addon's author). Without the layer (combat, the window open) a line says how.
--   pet         Pet missing / Pet dead -> no NPC and no click (casting is secure): the tooltip names Call Pet / Revive Pet
--   Restock and quiver/pouch keep their own click areas and detours (RestockLevel.lua, AmmoUpgrade.lua). Camp, gather, stealth, the group buffs, flask, elixir and scroll: no guide (no
--   vendor sells them; no campfire data exists) - their secure buttons stay as they are, and no click area is added.
-- In combat a click does nothing but say so (the rows that guide are out-of-combat rows, except ammo).

local _, ns = ...

local RG = {}
ns.RowGuide = RG

local Guard = ns.Guard("row guide")
local Stack = ns.AlertStack

local CALL_PET, REVIVE_PET = 883, 982
local KIND_WORDS = { arrow = "arrows", bullet = "shot" }
local BAG_WORD = { quiver = "a quiver", pouch = "an ammo pouch" }

local Plain = ns.Plain

local function InCombat() return InCombatLockdown() or (Stack.InCombat and Stack.InCombat()) end

local function Forced(key) return ns.Reminders and ns.Reminders.Forced and ns.Reminders.Forced(key) end

-- What a row's NPC must offer: entries for RestockLevel.Vendor ({ need, label }), or nil (no NPC guide for the row).
function RG.Needs(key)
	if key == "durability" then return { { need = "repair", label = "repair" } } end
	if key == "bags" then return { { need = "sell", label = "sell" } } end
	if key == "food" then return { { need = "food", label = "food" } } end
	if key == "ammo" then
		local rl = ns.RestockLevel
		local kind, word
		if rl and rl.RangedKind then kind, word = rl.RangedKind() end
		if Forced(key) and not kind then kind, word = "bullet", "gun" end
		if not kind then return nil end
		local list = { { need = kind, label = ("%s for your %s"):format(KIND_WORDS[kind], word or "weapon") } }
		local au = ns.AmmoUpgrade
		local mismatch = au and au.BagMismatch and au.BagMismatch()
		if mismatch and BAG_WORD[mismatch.need] then list[#list + 1] = { need = mismatch.need, label = BAG_WORD[mismatch.need] } end
		return list
	end
	return nil
end

-- The NPC for a row now: RestockLevel.Vendor's answer ({ name, place, covered, ... }) or nil. opts as RL.Vendor's.
function RG.Vendor(key, opts)
	local needs = RG.Needs(key)
	local rl = ns.RestockLevel
	if not (needs and rl and rl.Vendor) then return nil end
	opts = opts or {}
	opts.note = "Guide"
	return rl.Vendor(needs, opts)
end

local function Why(vendor)
	local rl = ns.RestockLevel
	return rl and rl.CoveredText and rl.CoveredText(vendor) or ""
end

-- The detour to a row's NPC. False when there is none or the arrow is off (said in chat).
function RG.Go(key, opts)
	if InCombat() then ns.Print("guide: after combat.") return false end
	opts = opts or {}
	opts.exact = true -- the click: the route planner's own searches
	local vendor = RG.Vendor(key, opts)
	if not vendor then ns.Print("guide: no NPC on the map is known for this.") return false end
	if not (ns.Nav and ns.Nav.GuideTo(vendor.place, { who = "guide", kind = "guide", key = key, name = vendor.name, why = Why(vendor) })) then
		return false
	end
	if RG.DetourStarted then RG.DetourStarted() end
	return vendor
end

-- The talents row's click without the secure layer (in combat, the window already open, no micro button): the
-- talents are never opened from addon code (rulebook "Blizzard windows: opened by the player, never from addon
-- code"), so it says how. Returns false: nothing was opened here.
function RG.OpenTalents()
	if InCombat() then ns.Print("guide: the talents open after combat.") return false end
	local hint = ns.Widgets and ns.Widgets.OpenHint and ns.Widgets.OpenHint("talents") or "open your talents"
	ns.Print("guide: " .. hint .. " to spend your talent points.")
	return false
end

-- What a click on the row does: "npc", "talents" or nil (nothing: the row has no click).
function RG.Action(key)
	if key == "talents" then return "talents" end
	if RG.Needs(key) then return "npc" end
	return nil
end

-- The guide's tooltip line for a row (nil: the row says nothing extra), from the quick estimate (no route search).
function RG.ClickLine(key)
	if key == "talents" then return "Click: open the talents" end
	local detour = ns.Nav and ns.Nav.InDetour and ns.Nav.InDetour()
	if detour and detour.kind == "guide" and detour.key == key then return "The arrow leads there; right-click it to go back." end
	local vendor = RG.Vendor(key)
	if vendor then return ("Click: guide me to %s (%s)"):format(vendor.name, Why(vendor)) end
	return nil
end

--------------------------------------------------------------------------------
-- The rows' mouse areas and tooltips
--------------------------------------------------------------------------------

local HEAD = {
	durability = "Your gear needs repair",
	ammo = "Low ammunition",
	bags = "Your bags are nearly full",
	food = "No food buff",
	talents = "Talent points to spend",
}
local GREY = { 0.52, 0.54, 0.57 }

local function PetLines()
	local _, class = UnitClass("player")
	if Plain(class, "string") ~= "HUNTER" then return "Pet", { "Summon your demon (spellbook or action bar)." } end
	local entry = Stack.Get("pet")
	local dead = entry and entry.text == "Pet dead"
	local spell = dead and REVIVE_PET or CALL_PET
	local ok, name = pcall(C_Spell.GetSpellName, spell)
	name = ok and Plain(name, "string") or (dead and "Revive Pet" or "Call Pet")
	return dead and "Pet dead" or "Pet missing", { ("Cast %s (spellbook or action bar)."):format(name) }
end

-- The bags row: what counts, and empty slots of an ammo bag (or a profession bag) that do not.
local function BagLines()
	local lines = { "Free slots in your bags (ammo pouches and quivers not counted)" }
	local rem = ns.Reminders
	for _, bag in ipairs(rem and rem.UncountedFree and rem.UncountedFree() or {}) do
		lines[#lines + 1] = ("%s: %d empty %s, not counted (%s)"):format(bag.name:gsub("^%l", string.upper), bag.free,
			bag.free == 1 and "slot" or "slots", bag.ammo and "ammo only" or "its trade goods only")
	end
	return lines
end

function RG.ShowTooltip(owner, key)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	if key == "pet" then
		local head, lines = PetLines()
		GameTooltip:SetText(head, NORMAL_FONT_COLOR:GetRGB())
		for _, line in ipairs(lines) do GameTooltip:AddLine(line, 1, 1, 1, true) end
		GameTooltip:Show()
		return
	end
	GameTooltip:SetText(HEAD[key] or key, NORMAL_FONT_COLOR:GetRGB())
	if key == "bags" then
		for index, line in ipairs(BagLines()) do
			if index == 1 then GameTooltip:AddLine(line, 1, 1, 1, true) else GameTooltip:AddLine(line, GREY[1], GREY[2], GREY[3], true) end
		end
	end
	local line = RG.ClickLine(key)
	if line then
		if InCombat() then GameTooltip:AddLine("After combat", NORMAL_FONT_COLOR:GetRGB())
		else GameTooltip:AddLine(line, GREEN_FONT_COLOR.r, GREEN_FONT_COLOR.g, GREEN_FONT_COLOR.b, true) end
	end
	GameTooltip:Show()
end

-- The rows with a guide area, and which part of the row it covers: the text only where the icon has a secure button.
local AREA = { durability = "row", ammo = "row", bags = "row", food = "text", talents = "row", pet = "row" }
local hits = {}

function RG.Click(key)
	if Forced(key) then return false end -- a sample: nowhere to go
	local action = RG.Action(key)
	if action == "talents" then return RG.OpenTalents() end
	if action == "npc" then return RG.Go(key) end
	return false
end

local function MakeHit(row, key)
	if not AREA[key] or hits[key] then return end
	local hit = CreateFrame("Button", nil, row)
	if AREA[key] == "text" then
		hit:SetPoint("TOPLEFT", row, "TOPLEFT", Stack.ICON + 2 + 2, 0)
		hit:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
	else
		hit:SetAllPoints(row)
	end
	hit.key = key
	if key ~= "pet" then hit:RegisterForClicks("LeftButtonUp") end
	hit:SetScript("OnEnter", Guard(function(self) RG.ShowTooltip(self, key) end))
	hit:SetScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
	if key ~= "pet" then
		hit:SetScript("OnClick", Guard(function()
			GameTooltip:Hide()
			RG.Click(key)
		end))
	end
	Stack.WatchHover(hit, key) -- after the scripts: the row's "Hide for now" box shows while the row is pointed at
	-- Talents: the left click is the player's own on Blizzard's Talents micro button (our secure layer, laid while the
	-- pointer is on the row out of combat; the "Hide for now" box sits beside the row, outside it).
	if key == "talents" and ns.Widgets and ns.Widgets.MicroLayer then
		ns.Widgets.MicroLayer(hit, "talents", {
			ready = function() return not Forced(key) and not (PlayerSpellsFrame and PlayerSpellsFrame:IsShown()) end,
			after = function() GameTooltip:Hide() end,
		})
	end
	hits[key] = hit
end
RG.Hit = function(key) return hits[key] end

if Stack and Stack.OnNewRow then Stack.OnNewRow(Guard(MakeHit)) end

--------------------------------------------------------------------------------
-- The detour ends with THAT NPC's window (within 40 yards of its place): a vendor's or a repair NPC's (MERCHANT_CLOSED)
--------------------------------------------------------------------------------

-- Listened to only from a row's detour on, until a window closes with none of ours held (plan 2026-10-12 Task 28).
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Guard(function(self)
	local opts = ns.Nav and ns.Nav.InDetour and ns.Nav.InDetour()
	if not (type(opts) == "table" and opts.kind == "guide") then self:UnregisterAllEvents() return end
	ns.Nav.EndDetourNear("guide")
end))
function RG.DetourStarted() events:RegisterEvent("MERCHANT_CLOSED") end
