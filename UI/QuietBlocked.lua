-- "Interface action failed because of an AddOn", the one that says nothing (0.99.387; the user 2026-12-04, report
-- 20261204-084435: "..."; his word: quiet it).
--
-- Facts (nine recorded stacks, SpookieProbe's blockedmsg, all the same): the map is opened in a fight; the quest list
-- beside it draws its rows (Blizzard_UIPanels_Game QuestMapFrame.lua, QuestLogQuests_AddQuestButton), and for each row
-- calls SmartNavigation_MarkFrameIgnored(button.Checkbox) - a flag for gamepad navigation. Blizzard's helper
-- (Blizzard_GamepadSmartNavigation/SecureHelper.lua) takes that flag only from secure code or out of combat; drawn
-- tainted in combat it refuses and calls DisplayInterfaceActionBlockedMessage. Nothing the player did was blocked: a
-- checkbox was not marked "skip me" for a gamepad. The list is drawn tainted because the map's own fields are written
-- by addon code (SpookieUI Map sets the map shown; SpookieProbe's taintmap: map.mapID -> SpookieUI_Map) - curing that is
-- the own-map-frame work, not this file.
--
-- So: that one caller's message is not shown. Every other "Interface action failed" - a real block - is shown as
-- before. Told apart by who calls: the helper's own file name in the stack. Counted in SpookieUIBlockedQuietTrace
-- (SpookieProbe's reports carry every SpookieUI...Trace table).
-- The message's function is a global of Blizzard's that the helper looks up as it calls (_G.Display...), so it is
-- wrapped in place; called from an already tainted path, the wrapper adds no taint of its own.

local _, ns = ...

local Q = {}
ns.QuietBlocked = Q

Q.CALLER = "GamepadSmartNavigation"

-- Wraps the game's message function once. Returns whether it is wrapped.
function Q.Install()
	local original = rawget(_G, "DisplayInterfaceActionBlockedMessage")
	if type(original) ~= "function" then return false end
	if Q.wrapped == original then return true end
	local trace = rawget(_G, "SpookieUIBlockedQuietTrace")
	if type(trace) ~= "table" then
		trace = { quieted = 0 }
		rawset(_G, "SpookieUIBlockedQuietTrace", trace)
	end
	local function Wrapped(...)
		local stack = debugstack and debugstack(2, 6, 0)
		if type(stack) == "string" and stack:find(Q.CALLER, 1, true) then
			trace.quieted = (trace.quieted or 0) + 1
			trace.last = date and date("%H:%M:%S") or nil
			trace.combat = InCombatLockdown() and true or false
			return
		end
		return original(...)
	end
	Q.wrapped = Wrapped
	rawset(_G, "DisplayInterfaceActionBlockedMessage", Wrapped)
	return true
end

Q.Install()
