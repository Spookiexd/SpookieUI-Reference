-- Finished tooltip lines kept per item (audit 2026-10-08 H4). Blizzard refreshes an item tooltip 5 times a second while
-- the pointer rests on it (GameTooltip_OnUpdate -> owner.UpdateTooltip every TOOLTIP_UPDATE_TIME = 0.2 s), and every
-- TooltipDataProcessor Item post-call runs again each time: before this, about 40 tables and 90 strings per refresh.
-- A module builds its lines once into a record (the same AddLine / AddDoubleLine calls it makes on the tooltip), keyed
-- by what they depend on; a refresh with the same key and stamps replays them: one lookup plus the AddLine calls.
--
--   local cache = ns.TooltipLines.New()
--   local lines = cache:Get(key, a, b)          -- a, b: values the lines depend on beside the key (nil allowed)
--   if not lines then
--       lines = cache:Start(key, a, b)          -- an empty record, kept under key with the stamps
--       Build(lines)                             -- lines:AddLine(...) / lines:AddDoubleLine(...)
--   end
--   ns.TooltipLines.Show(tooltip, lines)
--   cache:Clear()                               -- the data changed: every record goes
--
-- A cache holds at most 200 records; the 201st clears it (items hovered, not the whole bag).

local _, ns = ...

local TL = {}
ns.TooltipLines = TL

local MAX = 200

local Record = {}
Record.__index = Record
function Record:AddLine(text, r, g, b, wrap)
	self[#self + 1] = { false, text, r, g, b, wrap }
end
function Record:AddDoubleLine(left, right, r1, g1, b1, r2, g2, b2)
	self[#self + 1] = { true, left, right, r1, g1, b1, r2, g2, b2 }
end

local Cache = {}
Cache.__index = Cache

function TL.New()
	return setmetatable({ records = {}, size = 0, hits = 0, misses = 0 }, Cache)
end

function Cache:Get(key, a, b)
	local record = key ~= nil and self.records[key]
	if record and record.a == a and record.b == b then
		self.hits = self.hits + 1
		return record
	end
	return nil
end

function Cache:Start(key, a, b)
	self.misses = self.misses + 1
	local record = setmetatable({}, Record)
	record.a, record.b = a, b
	if key == nil then return record end
	if not self.records[key] then
		if self.size >= MAX then
			wipe(self.records)
			self.size = 0
		end
		self.size = self.size + 1
	end
	self.records[key] = record
	return record
end

function Cache:Clear()
	wipe(self.records)
	self.size = 0
end

-- Replays a record on a tooltip; returns how many lines it added.
function TL.Show(tooltip, record)
	for i = 1, #record do
		local line = record[i]
		if line[1] then
			tooltip:AddDoubleLine(line[2], line[3], line[4], line[5], line[6], line[7], line[8], line[9])
		else
			tooltip:AddLine(line[2], line[3], line[4], line[5], line[6])
		end
	end
	return #record
end
