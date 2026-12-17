-- Watching /roll results while an item is up, and ranking them: main spec rolls before
-- off spec rolls, fewer +1s of that kind first, then the highest roll. Only guild
-- members' rolls are counted: anyone else in the group is ignored.

local _, ns = ...

local Rolls = {}
ns.Rolls = Rolls

Rolls.session = nil

local rollPattern

local function buildPattern()
	local fmt = RANDOM_ROLL_RESULT or "%s rolls %d (%d-%d)"
	-- Swap the format tokens for markers, escape everything else, then put captures in.
	fmt = fmt:gsub("%%%d%$s", "\1"):gsub("%%%d%$d", "\2"):gsub("%%s", "\1"):gsub("%%d", "\2")
	local p = fmt:gsub("[%%%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
	p = p:gsub("\1", "(.+)"):gsub("\2", "(%%d+)")
	return "^" .. p .. "$"
end

-- "Moorwyn Stormgaard rolls 87 (1-100)" -> name, 87, 1, 100
function Rolls.parse(msg)
	if not ns.readable(msg) then return nil end
	rollPattern = rollPattern or buildPattern()
	local name, roll, lo, hi = msg:match(rollPattern)
	roll, lo, hi = tonumber(roll), tonumber(lo), tonumber(hi)
	if not name or not roll or not lo or not hi then return nil end
	return name, roll, lo, hi
end

function Rolls.classify(lo, hi)
	local cfg = ns.Ledger.config()
	if lo == cfg.msMin and hi == cfg.msMax then return "M" end
	if lo == cfg.osMin and hi == cfg.osMax then return "O" end
	return nil
end

local function itemIDFromLink(link)
	if type(link) ~= "string" then return nil end
	return tonumber(link:match("|Hitem:(%d+)"))
end
Rolls.itemIDFromLink = itemIDFromLink

-- Start watching rolls for an item. Starting again for the same item within a few
-- seconds (Gargul plus its own raid warning) keeps the rolls we already have.
function Rolls.start(itemLink, source)
	local s = Rolls.session
	local itemID = itemIDFromLink(itemLink)
	if s and s.open and itemID and s.itemID == itemID and GetTime() - s.started < 15 then
		return s
	end
	Rolls.session = {
		item = itemLink, itemID = itemID, source = source, started = GetTime(),
		open = true, rolls = {}, order = 0,
	}
	ns.fire("PLUSONE_ROLLS", "start")
	return Rolls.session
end

function Rolls.stop()
	local s = Rolls.session
	if s and s.open then
		s.open = false
		ns.fire("PLUSONE_ROLLS", "stop")
	end
end

function Rolls.clear()
	Rolls.session = nil
	ns.fire("PLUSONE_ROLLS", "clear")
end

function Rolls.add(name, roll, lo, hi)
	local s = Rolls.session
	if not s or not s.open then return nil end
	local key = ns.key(name)
	if not key then return nil end
	if not ns.Guild.has(key) then return nil end
	if ns.inGroup() then
		local group = ns.Guild.groupKeys()
		if not group[key] then return nil end
	end
	local kind = Rolls.classify(lo, hi)
	local r = s.rolls[key]
	if r then
		r.extra = (r.extra or 0) + 1   -- only the first roll counts
		ns.fire("PLUSONE_ROLLS", "roll")
		return r
	end
	s.order = s.order + 1
	r = { key = key, name = ns.displayName(name), roll = roll, lo = lo, hi = hi, kind = kind, order = s.order }
	s.rolls[key] = r
	ns.fire("PLUSONE_ROLLS", "roll")
	return r
end

local KIND_ORDER = { M = 1, O = 2 }

-- Rolls best first, each with plusOnes = that player's +1s of the kind they rolled.
-- In a raid that doesn't count +1s, it's just main spec, off spec, then highest roll.
function Rolls.ranked(session)
	session = session or Rolls.session
	local out = {}
	if not session then return out end
	local useCounts = ns.Raid.counting()
	for key, r in pairs(session.rolls) do
		if ns.Guild.has(key) then   -- the roster may have loaded since they rolled
			local ms, os = ns.Ledger.counts(key)
			r.plusOnes = (r.kind == "M" and ms) or (r.kind == "O" and os) or nil
			out[#out + 1] = r
		end
	end
	table.sort(out, function(a, b)
		local ka, kb = KIND_ORDER[a.kind] or 3, KIND_ORDER[b.kind] or 3
		if ka ~= kb then return ka < kb end
		local pa, pb = a.plusOnes or 0, b.plusOnes or 0
		if useCounts and pa ~= pb then return pa < pb end
		if a.roll ~= b.roll then return a.roll > b.roll end
		return a.order < b.order
	end)
	return out
end

-- Two rolls tied on everything that matters for first place.
function Rolls.tiedForFirst(list)
	local a, b = list[1], list[2]
	if not a or not b or not a.kind then return false end
	local samePlus = not ns.Raid.counting() or (a.plusOnes or 0) == (b.plusOnes or 0)
	return a.kind == b.kind and samePlus and a.roll == b.roll
end

ns.on("CHAT_MSG_SYSTEM", function(msg)
	if not Rolls.session or not Rolls.session.open then return end
	local name, roll, lo, hi = Rolls.parse(msg)
	if name then Rolls.add(name, roll, lo, hi) end
end)

-- A raid warning with an item link usually means "roll for this".
ns.on("CHAT_MSG_RAID_WARNING", function(msg)
	if not ns.readable(msg) then return end
	local link = msg:match("|c[^|]*|Hitem:[^|]+|h%[[^%]]*%]|h|r") or msg:match("|Hitem:[^|]+|h%[[^%]]*%]|h")
	if link then Rolls.start(link, "raidwarning") end
end)
