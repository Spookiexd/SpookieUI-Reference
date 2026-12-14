-- Training: "set waypoint" on a weapon master points SpookieUI's arrow there (What's Training? uses TomTom).
-- Replaces their Waypoint.lua in the load order; same three functions, same arguments.

local _, ns = ...
ns.WT = ns.WT or {}
local wt = ns.WT

function wt.npcUiMapId(info)
	if not info or not info.zone or info.x == nil or info.y == nil then return nil end
	return wt.zoneUiMapIds and wt.zoneUiMapIds[info.zone]
end

-- The arrow only takes a target while its switch is on (0.89.3: the arrow's own, Map & guide); with it off the waypoint
-- is not offered, and a "Guide me" press says how to turn it on (Nav.ArrowOffText).
function wt.arrowOn()
	local nav = ns.GetDB("navigation")
	return nav ~= nil and nav.arrow == true and ns.Nav ~= nil and ns.Nav.SetTarget ~= nil
end

function wt.canSetWaypoint(info)
	return wt.arrowOn() and wt.npcUiMapId(info) ~= nil
end

function wt.setWaypoint(info)
	local mapID = wt.npcUiMapId(info)
	if not wt.arrowOn() then
		ns.Print(ns.Nav and ns.Nav.ArrowOffText and ns.Nav.ArrowOffText(info and info.masterName or "the weapon master") or "the arrow is off.")
		return false
	end
	if not mapID then return false end
	-- npc: the target button near the master (Modules/Guide/Rares.lua), when the record names one.
	local npc = type(info.masterName) == "string" and { name = info.masterName, role = "Weapon Master", icon = "Interface\\Icons\\INV_Sword_04" } or nil
	ns.Nav.SetTarget({ mapID = mapID, x = info.x / 100, y = info.y / 100, title = info.masterName or info.name, note = "Weapon master", npc = npc })
	return true
end
