-- Guild roster, ranks, group members and who is allowed to change +1s.

local _, ns = ...

local Guild = {}
ns.Guild = Guild

Guild.name = nil
Guild.members = {}   -- key -> { name, rankIndex, rankName, classFile, online }
Guild.ranks = {}     -- rankIndex -> rank name (0 = guild master)
Guild.loaded = false

local refreshTimer

function Guild.request()
	if C_GuildInfo and C_GuildInfo.GuildRoster then
		C_GuildInfo.GuildRoster()
	elseif GuildRoster then
		GuildRoster()
	end
end

-- Ranks we have seen, kept between sessions so offline officers still count as officers
-- when their entries reach us through someone else.
local function rankCache()
	local g = Guild.name and ns.guildData(Guild.name)
	if not g then return nil end
	g.ranks = type(g.ranks) == "table" and g.ranks or {}
	return g.ranks
end

function Guild.refresh()
	if not IsInGuild or not IsInGuild() then
		if Guild.name then
			Guild.name, Guild.loaded = nil, false
			Guild.members = {}
			ns.fire("PLUSONE_GUILD_LEFT")
		end
		return
	end
	local guildName = GetGuildInfo("player")
	if not ns.readable(guildName) or guildName == "" then return end
	local total = GetNumGuildMembers()
	if not total or total == 0 then return end

	local members = {}
	for i = 1, total do
		local name, rankName, rankIndex, level, _, _, _, _, online, _, classFile = GetGuildRosterInfo(i)
		local key = ns.key(name)
		if key then
			members[key] = {
				name = ns.displayName(name),
				rankIndex = rankIndex,
				rankName = rankName,
				classFile = classFile,
				level = tonumber(level),
				online = online and true or false,
			}
		end
	end

	local ranks = {}
	local numRanks = GuildControlGetNumRanks and GuildControlGetNumRanks() or 0
	for i = 1, numRanks do
		ranks[i - 1] = GuildControlGetRankName(i)
	end

	local newGuild = Guild.name ~= guildName
	Guild.name = guildName
	Guild.members = members
	Guild.ranks = ranks
	Guild.loaded = true

	local cache = rankCache()
	if cache then
		for key, m in pairs(members) do
			if type(m.rankIndex) == "number" then
				cache[key] = m.rankIndex .. ":" .. (m.classFile or "")
			end
		end
	end

	if newGuild then ns.fire("PLUSONE_GUILD_READY", guildName) end
	ns.fire("PLUSONE_ROSTER")
end

local function scheduleRefresh()
	if refreshTimer then return end
	refreshTimer = ns.after(1, function()
		refreshTimer = nil
		Guild.refresh()
	end)
end

function Guild.member(key)
	return key and Guild.members[key] or nil
end

function Guild.rankOf(key)
	if not key then return nil end
	local m = Guild.members[key]
	if m and type(m.rankIndex) == "number" then return m.rankIndex end
	local cache = rankCache()
	local v = cache and cache[key]
	if type(v) == "string" then return tonumber(v:match("^(%d+)")) end
	return nil
end

function Guild.classOf(key)
	local m = Guild.members[key]
	if m and m.classFile then return m.classFile end
	local cache = rankCache()
	local v = cache and cache[key]
	if type(v) == "string" then
		local c = v:match("^%d+:(.+)$")
		if c and c ~= "" then return c end
	end
	return Guild.groupClass and Guild.groupClass[key] or nil
end

function Guild.rankName(index)
	return Guild.ranks[index] or ("Rank " .. tostring(index))
end

---------------------------------------------------------------------- guild or not

-- Is this player in our guild? Until the roster has loaded we can't tell, so yes.
-- The highest level in the guild: max level, without trusting the client's idea of
-- the level cap.
function Guild.maxLevel()
	local top
	for _, m in pairs(Guild.members) do
		if m.level and (not top or m.level > top) then top = m.level end
	end
	return top
end

function Guild.has(key)
	if not key then return false end
	if not Guild.loaded then return true end
	return Guild.members[key] ~= nil
end

local function groupUnits()
	local units = {}
	if ns.inRaid() then
		for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
	else
		units[1] = "player"
		for i = 1, 4 do units[#units + 1] = "party" .. i end
	end
	return units
end

local function unitInGuild(unit)
	if not UnitExists(unit) then return false end
	local key = ns.key(ns.unitName(unit))
	return key ~= nil and Guild.members[key] ~= nil
end

-- A guild group is led by someone in the guild, or has a guild master looter.
-- In anyone else's group (a pug) the roll window doesn't pop up by itself.
function Guild.isGuildGroup()
	if not ns.inGroup() or not Guild.loaded then return true end
	local leaderFound = false
	for _, unit in ipairs(groupUnits()) do
		if UnitExists(unit) and UnitIsGroupLeader and UnitIsGroupLeader(unit) then
			leaderFound = true
			if unitInGuild(unit) then return true end
		end
	end
	local ml = ns.Raid and ns.Raid.masterLooterUnit()
	if ml and unitInGuild(ml) then return true end
	return not leaderFound   -- can't tell who leads: don't get in the way
end

---------------------------------------------------------------------- permissions

-- Officers: guild ranks up to the configured one, plus anyone on the trusted list.
function ns.isEditor(key)
	if not key or not ns.Ledger.ready() then return false end
	local cfg = ns.Ledger.config()
	if cfg.trusted[key] then return true end
	local r = Guild.rankOf(key)
	return r ~= nil and r <= cfg.rank
end

-- Changing who counts as an officer is for the ranks themselves, not the trusted list.
function ns.canConfigure(key)
	if not key or not ns.Ledger.ready() then return false end
	local r = Guild.rankOf(key)
	if r == nil then return false end
	return r == 0 or r <= ns.Ledger.config().rank
end

function ns.iAmEditor()
	return ns.isEditor(ns.myKey())
end

function ns.iCanConfigure()
	return ns.canConfigure(ns.myKey())
end

---------------------------------------------------------------------- group

Guild.groupClass = {}

-- Keys of everyone in my party or raid, me included.
function Guild.groupKeys()
	local keys, classes = {}, {}
	local function add(unit)
		local name = ns.unitName(unit)
		local key = ns.key(name)
		if key then
			keys[key] = name
			local _, classFile = UnitClass(unit)
			classes[key] = classFile
		end
	end
	if IsInRaid and IsInRaid() then
		for i = 1, GetNumGroupMembers() do add("raid" .. i) end
	else
		add("player")
		if IsInGroup and IsInGroup() then
			for i = 1, 4 do
				if UnitExists("party" .. i) then add("party" .. i) end
			end
		end
	end
	Guild.groupClass = classes
	return keys
end

---------------------------------------------------------------------- events

ns.on("PLAYER_LOGIN", function()
	Guild.request()
	ns.every(120, Guild.request)
end)
ns.on("PLAYER_ENTERING_WORLD", function() Guild.request() scheduleRefresh() end)
ns.on("GUILD_ROSTER_UPDATE", scheduleRefresh)
ns.on("PLAYER_GUILD_UPDATE", function() Guild.request() scheduleRefresh() end)
ns.on("GROUP_ROSTER_UPDATE", function() ns.fire("PLUSONE_GROUP") end)
