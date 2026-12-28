-- Does this raid count +1s? The master looter is asked when they take master loot,
-- and the answer goes to everyone in the raid with PlusOne. When a raid doesn't count,
-- Gargul awards aren't logged and the roll window just ranks by roll.

local _, ns = ...

local Raid = {}
ns.Raid = Raid

local MAX_AGE = 12 * 3600
local wasMasterLooter = false
local lastModeHeard = 0
local queryTimer, answerTimer

local function state()
	local s = ns.db and ns.db.raid
	if type(s) ~= "table" then return nil end
	return s
end

local function clear()
	if ns.db then ns.db.raid = nil end
	ns.fire("PLUSONE_RAID_MODE")
end

-- True unless an officer said this raid doesn't count. Outside a group, everything counts.
function Raid.counting()
	local s = state()
	if not s or not ns.inGroup() then return true end
	return s.counting ~= false
end

-- Has anyone decided for the group we're in?
function Raid.known()
	return state() ~= nil and ns.inGroup()
end

function Raid.decidedBy()
	local s = state()
	return s and s.by or nil
end

local function groupChannel()
	if ns.inRaid() then return "RAID" end
	if ns.inGroup() then return "PARTY" end
	return nil
end

local function broadcast()
	local s, dist = state(), groupChannel()
	if s and dist then
		ns.Sync.send("M", (s.counting and "1" or "0") .. "~" .. s.at, dist)
	end
end

local function chat(msg)
	local dist = groupChannel()
	if not dist or ns.lockdown() then return end
	local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	if fn then pcall(fn, msg, dist) end
end

function Raid.choose(counting)
	if not ns.iAmEditor() then
		ns.print("Only officers can decide whether this raid counts +1s.")
		return
	end
	if not ns.inGroup() then
		ns.print("You're not in a group.")
		return
	end
	ns.db.raid = { counting = counting and true or false, at = ns.now(), by = ns.myName() }
	ns.fire("PLUSONE_RAID_MODE")
	broadcast()
	if counting then
		ns.print("This raid counts +1s.")
		if ns.db.settings.announce and not ns.quietChat() then chat("This raid counts +1s.") end
	else
		ns.print("This raid doesn't count +1s. Gargul awards won't be logged until you change it with /po raid.")
		if ns.db.settings.announce and not ns.quietChat() then chat("This raid doesn't count +1s.") end
	end
end

---------------------------------------------------------------------- master looter

-- The master looter's unit ("raid7", "party2", "player"), or nil without master loot.
function Raid.masterLooterUnit()
	if not ns.inGroup() or not (C_PartyInfo and C_PartyInfo.GetLootMethod) then return nil end
	local method, partyID, raidID = C_PartyInfo.GetLootMethod()
	local master = (Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter) or 2
	if method ~= master then return nil end
	if ns.inRaid() and raidID then return "raid" .. raidID end
	if partyID then return partyID == 0 and "player" or ("party" .. partyID) end
	return nil
end

function Raid.isMasterLooter()
	local unit = Raid.masterLooterUnit()
	if not unit then return false end
	return unit == "player" or (UnitIsUnit(unit, "player") and true or false)
end

local function setupPopup()
	if type(StaticPopupDialogs) ~= "table" or StaticPopupDialogs.PLUSONE_RAID_MODE then return end
	StaticPopupDialogs.PLUSONE_RAID_MODE = {
		text = "You're the master looter.\n\nDoes this raid count +1s?\n\n|cffaaaaaaItems are logged either way. Counting +1s also starts your loot session.|r",
		button1 = "Count +1s",
		button2 = "No +1s",
		OnAccept = function()
			Raid.choose(true)
			-- Counting +1s means loot goes through PlusOne: start the session too.
			local Session = ns.Session
			if Session and not Session.active() and Raid.isMasterLooter() then Session.start() end
		end,
		OnCancel = function(_, _, reason)
			if reason == "clicked" then Raid.choose(false) end
		end,
		OnEscape = function()
			ns.print("No answer, so +1s count. Change it any time with /po raid.")
		end,
		timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
	}
end

function Raid.ask()
	if not ns.iAmEditor() then
		ns.print("Only officers can decide whether this raid counts +1s.")
		return
	end
	setupPopup()
	StaticPopup_Show("PLUSONE_RAID_MODE")
end

-- Ask once each time you become master looter, unless this raid was already decided.
local function checkMasterLooter()
	if not ns.db or not ns.Ledger.ready() then return end
	local isML = ns.inGroup() and Raid.isMasterLooter()
	if not isML then
		wasMasterLooter = false
		return
	end
	if wasMasterLooter then return end
	wasMasterLooter = true
	if Raid.known() or not ns.iAmEditor() then return end
	Raid.ask()
end

---------------------------------------------------------------------- messages

function Raid.onMode(rest, sender, dist)
	if dist ~= "RAID" and dist ~= "PARTY" then return end
	local c, at = rest:match("^([01])~(%d+)$")
	at = tonumber(at)
	if not c or not at then return end
	if not ns.isEditor(ns.key(sender)) then return end
	lastModeHeard = GetTime()
	local s = state()
	if s and s.at and s.at > at then return end
	ns.db.raid = { counting = c == "1", at = at, by = sender }
	ns.fire("PLUSONE_RAID_MODE")
end

-- Someone who just joined asks what was decided; one officer who knows answers.
function Raid.onQuery(_, dist)
	if dist ~= "RAID" and dist ~= "PARTY" then return end
	if not Raid.known() or not ns.iAmEditor() or answerTimer then return end
	local asked = GetTime()
	answerTimer = ns.after(1 + math.random() * 3, function()
		answerTimer = nil
		if lastModeHeard >= asked then return end
		broadcast()
	end)
end

local function queryLater()
	ns.cancel(queryTimer)
	queryTimer = ns.after(6, function()
		queryTimer = nil
		if ns.inGroup() and not Raid.known() and groupChannel() then
			ns.Sync.send("N", "", groupChannel())
		end
	end)
end

---------------------------------------------------------------------- events

ns.on("PLAYER_ENTERING_WORLD", function()
	local s = state()
	if s and (not ns.inGroup() or ns.now() - (s.at or 0) > MAX_AGE) then clear() end
	ns.after(6, checkMasterLooter)
	queryLater()
end)
ns.on("PARTY_LOOT_METHOD_CHANGED", function() ns.after(0.5, checkMasterLooter) end)
ns.on("GROUP_JOINED", function() queryLater() end)
ns.on("GROUP_LEFT", function()
	wasMasterLooter = false
	clear()
end)
ns.on("PLUSONE_GUILD_READY", function() ns.after(2, checkMasterLooter) end)
