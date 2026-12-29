-- Watching /roll results while an item is up, and ranking them: main spec rolls before
-- off spec rolls, then rank priority if the guild uses it (raiders, then trials, then
-- alts), fewer +1s of that kind first, then the highest roll. Only guild members' rolls
-- are counted: anyone else in the group is ignored.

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
		open = true, rolls = {}, order = 0, passed = {},
	}
	ns.fire("PLUSONE_ROLLS", "start")
	return Rolls.session
end

-- Quiet raid chat (a guild setting): only roll calls and who won are posted. Players
-- with PlusOne get the rest from their own PlusOne.
function ns.quietChat()
	return ns.Ledger.ready() and ns.Ledger.config().quiet == true
end

-- May we post raid warnings: raid lead or assist in a raid (or everyone is assist).
function ns.canRaidWarn()
	if not ns.inRaid() then return false end
	if UnitIsGroupLeader and UnitIsGroupLeader("player") then return true end
	if UnitIsGroupAssistant and UnitIsGroupAssistant("player") then return true end
	if IsEveryoneAssistant and IsEveryoneAssistant() then return true end
	return false
end

local raidWarningRefused   -- said once that the game refused one

-- Raid warning when we may (leader or assistant in a raid), raid or party chat otherwise.
-- If the game refuses the raid warning, it goes to raid chat instead.
-- essential: still posted with quiet raid chat on (roll calls).
function Rolls.say(msg, essential)
	if not ns.inGroup() or ns.lockdown() then return end
	if not essential and ns.quietChat() then return end
	local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	if not fn then return end
	local dist = ns.inRaid() and "RAID" or "PARTY"
	if ns.canRaidWarn() then dist = "RAID_WARNING" end
	local ok, err = pcall(fn, msg, dist)
	if not ok and dist == "RAID_WARNING" then
		pcall(fn, msg, "RAID")
		if not raidWarningRefused then
			raidWarningRefused = true
			ns.print(("The game wouldn't post a raid warning (%s), so roll calls go to raid chat."):format(tostring(err)))
		end
	end
end

-- The words Gargul uses too, so everyone's roll buttons (PlusOne or Gargul) pick it up.
function Rolls.announce(itemLink, seconds)
	Rolls.say(("You have %d seconds to roll on %s"):format(seconds, itemLink), true)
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
	-- A reroll for a tie: only the tied players, and only their first reroll counts.
	if s.reroll then
		local r = s.rolls[key]
		if not s.reroll[key] or not r then return nil end
		if r.reroll then
			r.extra = (r.extra or 0) + 1
		else
			r.reroll = roll
		end
		ns.fire("PLUSONE_ROLLS", "roll")
		return r
	end
	local kind = Rolls.classify(lo, hi)
	s.passed[key] = nil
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

-- A raider pressed Pass (their PlusOne tells the loot master). In a tie reroll,
-- passing gives up the tie.
function Rolls.pass(key, session)
	local s = session or Rolls.session
	if not s or not s.open or not key then return false end
	if s.reroll then
		local r = s.rolls[key]
		if not s.reroll[key] or not r or r.reroll then return false end
		r.reroll, r.forfeit = 0, true
	else
		if s.rolls[key] then return false end
		s.passed[key] = true
	end
	ns.fire("PLUSONE_ROLLS", "roll")
	return true
end

local KIND_ORDER = { M = 1, O = 2 }

-- Rank priority (a guild setting): each guild rank counts as a raider (1), trial (2) or
-- alt (3), and lower goes first. A rank the setting doesn't mention counts as an alt;
-- a player whose rank isn't known yet goes last (4). nil when the guild doesn't use
-- it, or the raid doesn't count +1s.
Rolls.TIERS = { "Raider", "Trial", "Alt" }

function Rolls.tier(key)
	local map = ns.Ledger.config().rankPrio
	if type(map) ~= "table" or not ns.Raid.counting() then return nil end
	local r = ns.Guild.rankOf(key)
	if r == nil then return 4 end
	return map[r] or 3
end

-- What to show next to a roll that rank priority puts behind the raiders ("Trial",
-- "Alt"), or nil.
function Rolls.tierName(r)
	if not r or not r.tier or r.tier <= 1 then return nil end
	return Rolls.TIERS[r.tier] or "rank unknown"
end

-- Rolls best first, each with plusOnes = that player's +1s of the kind they rolled.
-- Main spec before off spec; then rank priority, if the guild uses it (tier, see
-- Rolls.tier); then raiders with the item on their TMB wishlist (wishOrder = their place
-- on their own list, lower wins); then fewer +1s; then the highest roll. In a raid that
-- doesn't count +1s, it's just main spec, off spec, then highest roll.
-- exclude: keys to leave out (winners of other copies of the item).
function Rolls.ranked(session, exclude)
	session = session or Rolls.session
	local out = {}
	if not session then return out end
	local useCounts = ns.Raid.counting()
	for key, r in pairs(session.rolls) do
		if ns.Guild.has(key) and not (exclude and exclude[key]) then   -- the roster may have loaded since they rolled
			local ms, os = ns.Ledger.counts(key)
			r.plusOnes = (r.kind == "M" and ms) or (r.kind == "O" and os) or nil
			r.wishOrder = useCounts and r.kind == "M" and session.itemID
				and ns.Wishlist.order(key, session.itemID) or nil
			r.tier = r.kind and Rolls.tier(key) or nil
			out[#out + 1] = r
		end
	end
	table.sort(out, function(a, b)
		local ka, kb = KIND_ORDER[a.kind] or 3, KIND_ORDER[b.kind] or 3
		if ka ~= kb then return ka < kb end
		local ta, tb = a.tier or 0, b.tier or 0
		if ta ~= tb then return ta < tb end
		local wa, wb = a.wishOrder or math.huge, b.wishOrder or math.huge
		if wa ~= wb then return wa < wb end
		local pa, pb = a.plusOnes or 0, b.plusOnes or 0
		if useCounts and pa ~= pb then return pa < pb end
		if a.roll ~= b.roll then return a.roll > b.roll end
		local ra, rb = a.reroll or -1, b.reroll or -1
		if ra ~= rb then return ra > rb end
		return a.order < b.order
	end)
	return out
end

-- Where a player stands for an item before anyone rolls, by the same rules as
-- Rolls.ranked: if everyone in the group (guild members) rolled `kind`, how many
-- would be ahead of them on rank, wishlist and +1s, and how many level with them (the
-- roll decides between those). Returns place (1 = first), level, total.
function Rolls.standing(key, itemID, kind)
	local useCounts = ns.Raid.counting()
	local function rank(k)
		local ms, os = ns.Ledger.counts(k)
		local wish = useCounts and kind == "M" and itemID and ns.Wishlist.order(k, itemID) or math.huge
		local plus = useCounts and (kind == "M" and ms or os) or 0
		return wish, plus, Rolls.tier(k) or 0
	end
	local myWish, myPlus, myTier = rank(key)
	local ahead, level, total = 0, 0, 0
	local group = ns.inGroup() and ns.Guild.groupKeys() or { [key] = true }
	group[key] = group[key] or true
	for k in pairs(group) do
		if k == key or ns.Guild.has(k) then
			total = total + 1
			if k ~= key then
				local w, p, t = rank(k)
				if t < myTier or (t == myTier and (w < myWish or (w == myWish and p < myPlus))) then
					ahead = ahead + 1
				elseif t == myTier and w == myWish and p == myPlus then
					level = level + 1
				end
			end
		end
	end
	return ahead + 1, level, total
end

local function tied(a, b)
	if not a or not b or not a.kind then return false end
	local samePlus = not ns.Raid.counting() or (a.plusOnes or 0) == (b.plusOnes or 0)
	return a.kind == b.kind and a.wishOrder == b.wishOrder and samePlus and a.roll == b.roll
		and a.reroll == b.reroll
end

-- Two rolls tied on everything that matters for first place.
function Rolls.tiedForFirst(list)
	return tied(list[1], list[2])
end

-- Everyone tied for first place, best first.
function Rolls.tiedKeys(list)
	local out = {}
	if not Rolls.tiedForFirst(list) then return out end
	for _, r in ipairs(list) do
		if tied(list[1], r) then out[#out + 1] = r.key end
	end
	return out
end

-- Who has answered a roll: names of those who rolled, passed, and haven't yet
-- (guild members in the group, not counting `me`, the loot master). In a tie reroll,
-- only the tied players.
function Rolls.answers(session, me)
	local s = session or Rolls.session
	local rolled, passed, waiting = {}, {}, {}
	if not s then return rolled, passed, waiting end
	local function nameOf(key)
		local r = s.rolls[key]
		return (r and r.name) or (ns.UI and ns.UI.nameOf(key)) or key
	end
	local keys = {}
	if s.reroll then
		for key in pairs(s.reroll) do keys[#keys + 1] = key end
	else
		for key in pairs(ns.inGroup() and ns.Guild.groupKeys() or {}) do
			if ns.Guild.has(key) and (key ~= me or s.rolls[key]) then keys[#keys + 1] = key end
		end
		for key in pairs(s.rolls) do
			local found = false
			for _, k in ipairs(keys) do if k == key then found = true break end end
			if not found then keys[#keys + 1] = key end
		end
	end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local r = s.rolls[key]
		if s.reroll then
			if r and r.forfeit then
				passed[#passed + 1] = nameOf(key)
			elseif r and r.reroll then
				rolled[#rolled + 1] = nameOf(key)
			else
				waiting[#waiting + 1] = nameOf(key)
			end
		elseif r then
			rolled[#rolled + 1] = nameOf(key)
		elseif s.passed[key] then
			passed[#passed + 1] = nameOf(key)
		else
			waiting[#waiting + 1] = nameOf(key)
		end
	end
	return rolled, passed, waiting
end

ns.on("CHAT_MSG_SYSTEM", function(msg)
	if not Rolls.session or not Rolls.session.open then return end
	local name, roll, lo, hi = Rolls.parse(msg)
	if name then Rolls.add(name, roll, lo, hi) end
end)

-- A raid warning with an item link usually means "roll for this". Not while we run a
-- loot session: then our own rolls are started by the session.
ns.on("CHAT_MSG_RAID_WARNING", function(msg)
	if not ns.readable(msg) then return end
	if ns.Session and ns.Session.isLootMaster() then return end
	local link = msg:match("|c[^|]*|Hitem:[^|]+|h%[[^%]]*%]|h|r") or msg:match("|Hitem:[^|]+|h%[[^%]]*%]|h")
	if link then Rolls.start(link, "raidwarning") end
end)
