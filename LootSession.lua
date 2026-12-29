-- Loot sessions: the master looter hands out loot with PlusOne.
--
-- The group uses the game's master loot. The master looter starts a session (PlusOne
-- makes them master looter if they lead the group). Every item on a corpse they open
-- that the game leaves to the master looter (the loot threshold and up, so uncommon,
-- rare and epic by default) goes on the session's list. They roll it off with PlusOne, the roll window ranks the
-- rolls, and Award gives it straight to the winner from the corpse. The disenchanter
-- gets what nobody wants, logged without a +1. An item the master looter takes
-- themselves can be rolled and awarded later, and goes by trade (Trade.lua).
--
-- An item is only logged once the game has actually handed it out.
--
-- Raiders need nothing special: they roll with the PlusOne roll buttons or /roll.
-- Their PlusOne learns who runs the session, tells the loot master when they pass,
-- and opens the roll buttons for a tie reroll.
--
-- Messages (raid or party channel):
--   S  a session: id~master looter~disenchanter~quality
--   X  the session ended: id
--   Z  rolls closed (the loot master stopped them): itemID
-- Whispers:
--   R  raider to loot master: I pass on this item: itemID
--   T  loot master to the tied players: reroll now: itemID~seconds~kind

local _, ns = ...

local Session = {}
ns.Session = Session

local HANDOUT_WAIT = 1.5   -- a hand-out that hasn't cleared its slot by then didn't go through
local COUNTDOWN = 5        -- the last seconds of a roll are counted down in chat
local REMIND_AFTER = 60    -- someone won an item that's still on the corpse: remind after this...
local REMIND_EVERY = 120   -- ...and again this often until it's handed out
local REROLL_SECONDS = 15

local session           -- { id, ml, mlName, de, started }
local items = {}        -- master looter only: the items of this session, oldest first
local lootOpen = false  -- the master looter's loot window is open
local handouts = {}     -- slot -> a GiveMasterLoot waiting for its result
local handoutOrder = 0

---------------------------------------------------------------------- helpers

local function groupChannel()
	if ns.inRaid() then return "RAID" end
	if ns.inGroup() then return "PARTY" end
	return nil
end

local function send(kind, rest, dist, target)
	return ns.Sync.send(kind, rest, dist, target)
end

-- The unit of a group member, by key.
local function unitOf(key)
	if not key then return nil end
	if key == ns.myKey() then return "player" end
	if ns.inRaid() then
		for i = 1, (GetNumGroupMembers() or 0) do
			local u = "raid" .. i
			if ns.key(ns.unitName(u)) == key then return u end
		end
	elseif ns.inGroup() then
		for i = 1, 4 do
			local u = "party" .. i
			if UnitExists(u) and ns.key(ns.unitName(u)) == key then return u end
		end
	end
	return nil
end
Session.unitOf = unitOf

local function nameOf(key)
	local unit = unitOf(key)
	return (unit and ns.unitName(unit)) or (ns.Guild.members[key] and ns.Guild.members[key].name) or key
end

-- essential: still posted with quiet raid chat on (who won).
local function lootLine(msg, essential)
	local dist = groupChannel()
	if not dist or ns.lockdown() then return end
	if not essential and ns.quietChat() then return end
	local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	if fn then pcall(fn, msg, dist) end
end
Session.say = lootLine

---------------------------------------------------------------------- state

function Session.active()
	return session ~= nil
end

function Session.info()
	return session
end

function Session.isLootMaster()
	return session ~= nil and session.ml == ns.myKey()
end

-- Is this player the one running the session we're in?
function Session.isLootMasterKey(key)
	return session ~= nil and key ~= nil and session.ml == key
end

function Session.items()
	return items
end

-- The disenchanter picked last time, if they're in the group now.
function Session.rememberedDE()
	local key = ns.db and ns.db.settings.lastDE
	if key and unitOf(key) and ns.Guild.has(key) then return key end
	return nil
end

function Session.disenchanter()
	return session and session.de
end

-- Is the group on master loot, with us as the master looter?
function Session.masterLoot()
	return ns.Raid.isMasterLooter()
end

-- Items of this quality and up go to the master looter (2 = uncommon).
local function lootThreshold()
	return GetLootThreshold and tonumber(GetLootThreshold()) or 2
end
Session.lootThreshold = lootThreshold

local SAVED = { "key", "guid", "link", "itemID", "state", "given", "kind", "plusOne", "how", "done", "keptAt" }

local function persist()
	if not ns.db then return end
	if not session then ns.db.session = nil return end
	local saved = {
		id = session.id, ml = session.ml, mlName = session.mlName, de = session.de,
		started = session.started, at = ns.now(),
	}
	if Session.isLootMaster() then
		saved.items = {}
		for _, e in ipairs(items) do
			local copy = {}
			for _, f in ipairs(SAVED) do copy[f] = e[f] end
			if e.decision then copy.decision = { to = e.decision.to, kind = e.decision.kind, plusOne = e.decision.plusOne, how = e.decision.how, sent = e.decision.sent } end
			saved.items[#saved.items + 1] = copy
		end
	end
	ns.db.session = saved
end

local function changed()
	persist()
	ns.fire("PLUSONE_SESSION")
end

local function startPayload()
	return table.concat({ session.id, session.ml, session.de or "", tostring(lootThreshold()) }, "~")
end

local function announce()
	local dist = groupChannel()
	if session and dist then send("S", startPayload(), dist) end
end

-- Roster changes come in bursts while a raid forms: say it once they settle.
local announceTimer
local function announceSoon()
	ns.cancel(announceTimer)
	announceTimer = ns.after(3, function()
		announceTimer = nil
		announce()
	end)
end

local closeRollsQuietly   -- below, with the rolls

local remindTicker

local function endSession(reason)
	if not session then return end
	if remindTicker then
		remindTicker:Cancel()
		remindTicker = nil
	end
	if session.ml == ns.myKey() then
		local left = {}
		for _, e in ipairs(items) do
			if e.state == "kept" and not e.done then left[#left + 1] = e.link end
		end
		if #left > 0 then
			ns.print(("|cffff8800Still in your bags, not awarded:|r %s. Roll them with /po roll and trade them by hand."):format(table.concat(left, ", ")))
		end
	end
	for _, h in pairs(handouts) do ns.cancel(h.timer) end
	for _, e in ipairs(items) do closeRollsQuietly(e) end
	handouts = {}
	session = nil
	items = {}
	if reason then ns.print(reason) end
	changed()
end

---------------------------------------------------------------------- the raiders' side

local function onStart(rest, sender, skey)
	local id, ml, de = rest:match("^([^~]+)~([^~]+)~([^~]*)~(%d+)$")
	if not id or skey ~= ml or skey == ns.myKey() then return end
	if not ns.isEditor(skey) or not unitOf(skey) then return end
	if session and session.id ~= id and session.ml ~= ml and unitOf(session.ml) then
		ns.print(("%s started a loot session, but %s's is still running."):format(sender, nameOf(session.ml)))
		return
	end
	local new = not session or session.id ~= id
	local oldDe = session and session.de
	session = {
		id = id, ml = ml, mlName = ns.displayName(sender) or sender, de = de ~= "" and de or nil,
		started = session and session.id == id and session.started or ns.now(), whisper = sender,
	}
	if new then
		ns.print(("%s started a loot session: they hand out loot with PlusOne. Roll with the roll buttons (or /roll) when an item is up."):format(session.mlName))
	end
	if session.de and session.de ~= oldDe then
		ns.print(("Disenchanter: %s."):format(nameOf(session.de)))
	end
	changed()
end

local function onEnd(rest, skey)
	local id = rest:match("^([^~]+)")
	if not session or id ~= session.id or skey ~= session.ml then return end
	endSession(("%s ended the loot session."):format(nameOf(session.ml)))
end

---------------------------------------------------------------------- the corpse

-- Who a master loot candidate is. Forever gives "First-Last", or just "First":
-- then it's the one group member with that first name.
local function candidateKey(name)
	if not ns.readable(name) or name == "" then return nil end
	local key = ns.key(name)
	if not key or key:find(" ", 1, true) then return key end
	local match
	for k in pairs(ns.Guild.groupKeys()) do
		if k == key or k:match("^(%S+)") == key then
			if match then return nil, true end
			match = k
		end
	end
	return match
end
Session.candidateKey = candidateKey

-- The candidate number of a player for a loot slot, or nil and why not.
local function candidateIndex(slot, key)
	if not GetMasterLootCandidate then return nil, "missing" end
	local ambiguous = false
	for i = 1, 40 do
		local name = GetMasterLootCandidate(slot, i)
		if name then
			local k, twoOf = candidateKey(name)
			if k == key then return i end
			if twoOf and ns.key(name) == (key:match("^(%S+)")) then ambiguous = true end
		end
	end
	return nil, ambiguous and "ambiguous" or "notCandidate"
end

local function slotQuality(slot)
	local _, _, _, _, quality = GetLootSlotInfo(slot)
	return tonumber(quality)
end

local function slotSource(slot)
	local guid = GetLootSourceInfo and GetLootSourceInfo(slot)
	return guid or "?"
end

-- The item is still in its slot of the open loot window.
local function inSlot(e)
	if not lootOpen or not e.slot then return false end
	return GetLootSlotLink(e.slot) == e.link
end

local function onCorpse(e)
	return e.state == "corpse" or e.state == "rolling" or e.state == "rolled" or e.state == "waiting"
		or e.state == "giving"
end

function Session.entry(key)
	for _, e in ipairs(items) do
		if e.key == key then return e end
	end
	return nil
end

-- The session item a roll session is about, if any.
function Session.entryForRolls(s)
	return s and s.lootKey and Session.entry(s.lootKey) or nil
end

-- The item whose rolls are open now, if any.
function Session.rolling()
	for _, e in ipairs(items) do
		if e.rolls and e.rolls.open then return e end
	end
	return nil
end

-- An item's rolls, best first, without whoever won another copy from the same rolls.
function Session.ranked(e)
	local s = e and e.rolls
	if not s then return {} end
	local exclude
	for k, winner in pairs(s.awarded or {}) do
		if k ~= e.key then
			exclude = exclude or {}
			exclude[winner] = true
		end
	end
	return ns.Rolls.ranked(s, exclude)
end

-- "MS 87, wishlist #2, MS +1s: 1" for the raid.
local function describeRoll(r)
	local kind = (r.kind == "M" and "MS") or (r.kind == "O" and "OS") or (r.lo .. "-" .. r.hi)
	local parts = { kind .. " " .. r.roll }
	if r.reroll and r.reroll > 0 then parts[1] = parts[1] .. ", reroll " .. r.reroll end
	local tier = ns.Rolls.tierName(r)
	if tier then parts[#parts + 1] = tier end
	if r.wishOrder then parts[#parts + 1] = "wishlist #" .. r.wishOrder end
	if r.plusOnes and ns.Raid.counting() then parts[#parts + 1] = ("%s +1s: %d"):format(kind, r.plusOnes) end
	return table.concat(parts, ", ")
end

-- Tell the raid who's first once the rolls are in. The loot master still awards it.
local function announceResult(e)
	local list = Session.ranked(e)
	local first = list[1]
	if not first or not first.kind then
		lootLine(("Nobody rolled on %s."):format(e.link))
	elseif ns.Rolls.tiedForFirst(list) then
		local names = {}
		for _, key in ipairs(ns.Rolls.tiedKeys(list)) do names[#names + 1] = e.rolls.rolls[key].name end
		lootLine(("%s is a tie between %s (%s)."):format(e.link, table.concat(names, " and "), describeRoll(first)))
	else
		local msg = ("%s wins %s (%s)."):format(first.name, e.link, describeRoll(first))
		if #msg > 255 then msg = ("%s wins %s."):format(first.name, e.link) end
		lootLine(msg)
	end
end

local function clearRollTimers(e)
	ns.cancel(e.rollTimer)
	for _, t in ipairs(e.countTimers or {}) do ns.cancel(t) end
	e.rollTimer, e.countTimers = nil, nil
end

-- Close an item's rolls without a word (it left the corpse, the session ended).
function closeRollsQuietly(e)
	clearRollTimers(e)
	local s = e.rolls
	if s and s.open then
		if ns.Rolls.session == s then ns.Rolls.stop() else s.open = false end
	end
	if e.state == "rolling" then e.state = "rolled" end
end

-- The rolls are in (time's up, or the loot master stopped them early).
local function endRoll(e)
	local s = e.rolls
	clearRollTimers(e)
	if not s or not s.open then return false end
	if ns.Rolls.session == s then ns.Rolls.stop() else s.open = false end
	ns.Rolls.say("Stop your rolls!")
	-- Raiders' PlusOne closes its roll window (with quiet raid chat there's no "Stop your rolls!").
	local dist = groupChannel()
	if dist then send("Z", tostring(e.itemID or 0), dist) end
	if e.state == "rolling" then e.state = "rolled" end
	announceResult(e)
	changed()
	return true
end

-- The timer, and the last seconds counted down in chat.
local function startRollTimers(e, seconds)
	clearRollTimers(e)
	local s = e.rolls
	s.endsAt = GetTime() + seconds
	e.rollEndsAt, e.rollLength = s.endsAt, seconds
	e.countTimers = {}
	if seconds > COUNTDOWN + 2 then
		for left = COUNTDOWN, 1, -1 do
			if left == COUNTDOWN or left <= 3 then
				e.countTimers[#e.countTimers + 1] = ns.after(seconds - left, function()
					if e.rolls == s and s.open then
						ns.Rolls.say(left == COUNTDOWN and ("%d seconds left to roll!"):format(left) or tostring(left))
					end
				end)
			end
		end
	end
	e.rollTimer = ns.after(seconds, function()
		if e.rolls == s then endRoll(e) end
	end)
end

-- Two of the same item: the next copy is decided by the same rolls, without the winner.
local function shareRolls(e, winner)
	local s = e.rolls
	if not s then return end
	s.awarded = s.awarded or {}
	s.awarded[e.key] = winner
	for _, o in ipairs(items) do
		if o ~= e and not o.done and o.itemID == e.itemID and not o.rolls
			and (o.state == "corpse" or o.state == "kept") then
			o.rolls = s
			if o.state == "corpse" then o.state = "rolled" end
			local list = Session.ranked(o)
			if list[1] and list[1].kind then
				lootLine(("Another %s: %s is next in line (%s)."):format(o.link, list[1].name, describeRoll(list[1])))
			end
			if ns.LootWindow then ns.LootWindow.select(o) end
			return
		end
	end
end

---------------------------------------------------------------------- handing out

-- An item reached its new owner: log it and tell the raid.
local function finish(e, to, kind, plusOne, how)
	e.decision = nil
	e.given, e.kind, e.plusOne, e.how = to, kind, plusOne, how
	local name = nameOf(to)
	if how == "keep" then
		e.state, e.keptAt = "kept", ns.now()
		ns.print(("%s is in your bags. Roll it or award it later, and PlusOne helps you trade it."):format(e.link))
	elseif how == "de" then
		e.state, e.done = "disenchanted", true
		ns.Actions.disenchant(name, e.itemID)
		lootLine(("%s goes to %s to disenchant."):format(e.link, name))
	else
		e.state, e.done = "given", true
		ns.Actions.adjust(name, kind or "M", plusOne and 1 or 0, { itemID = e.itemID })
		local plus = plusOne and (" (" .. ns.kindLabel(kind or "M") .. " +1)") or ""
		local r = e.rolls and e.rolls.rolls[to]
		if r then
			lootLine(("%s won %s with %d%s."):format(name, e.link, r.roll, plus), true)
		else
			lootLine(("%s goes to %s%s."):format(e.link, name, plus), true)
		end
		shareRolls(e, to)
	end
	changed()
end

local LOOT_ERRORS = {
	{ "ERR_LOOT_MASTER_INV_FULL", "%s's bags are full." },
	{ "ERR_LOOT_MASTER_UNIQUE_ITEM", "%s can't carry another one of these." },
	{ "ERR_ITEM_MAX_COUNT", "%s can't carry another one of these." },
	{ "ERR_LOOT_TOO_FAR", "%s is too far away." },
	{ "ERR_LOOT_PLAYER_NOT_FOUND", "%s can't receive this item." },
	{ "ERR_LOOT_MASTER_OTHER", "The game wouldn't give it to %s." },
}

local function lootError(message)
	if not ns.readable(message) then return nil end
	for _, x in ipairs(LOOT_ERRORS) do
		local text = _G[x[1]]
		if type(text) == "string" and text ~= "" and message == text then return x[2] end
	end
	return nil
end

-- A hand-out didn't go through: the item stays where it was, nothing is logged.
local function failed(h, why)
	if handouts[h.slot] == h then handouts[h.slot] = nil end
	ns.cancel(h.timer)
	local e = h.e
	e.decision = nil
	e.state = h.before or "rolled"
	ns.print(("|cffff8800%s didn't go to %s:|r %s Nothing was logged."):format(e.link, nameOf(h.to), why:format(nameOf(h.to))))
	changed()
end

local function succeeded(h)
	if handouts[h.slot] == h then handouts[h.slot] = nil end
	ns.cancel(h.timer)
	h.e.slot = nil
	finish(h.e, h.to, h.kind, h.plusOne, h.how)
end

-- Give the item from the corpse to whoever was decided on.
local function handOut(e)
	local d = e.decision
	if not d then return false end
	if not inSlot(e) then
		e.state = "waiting"
		changed()
		ns.print(("Open the loot on the corpse again and PlusOne gives %s to %s."):format(e.link, nameOf(d.to)))
		return true
	end
	local index, why = candidateIndex(e.slot, d.to)
	if not index then
		e.decision = nil
		e.state = e.state == "waiting" and "rolled" or e.state
		if why == "ambiguous" then
			ns.print(("Two players in the group have %s's first name, so PlusOne can't tell who the game means. Hand %s out from the game's loot window."):format(nameOf(d.to), e.link))
		else
			ns.print(("%s can't take %s from this corpse (too far away, offline, or not there for the kill). Pick someone else, or right-click it to take it yourself and trade it."):format(nameOf(d.to), e.link))
		end
		changed()
		return false
	end
	local before = e.state == "waiting" and "rolled" or e.state
	e.state = "giving"
	d.sent = true
	handoutOrder = handoutOrder + 1
	local h = { e = e, slot = e.slot, to = d.to, kind = d.kind, plusOne = d.plusOne, how = d.how,
		before = before, order = handoutOrder }
	handouts[e.slot] = h
	if GiveMasterLoot then GiveMasterLoot(e.slot, index) end
	if handouts[h.slot] == h then
		h.timer = ns.after(HANDOUT_WAIT, function()
			if handouts[h.slot] ~= h then return end
			if not lootOpen then
				-- Can't look any more: we'll know when the corpse is opened again.
				handouts[h.slot] = nil
				e.state = "waiting"
				changed()
			elseif GetLootSlotLink(h.slot) == e.link then
				failed(h, "The game didn't hand it out.")
			else
				succeeded(h)
			end
		end)
	end
	changed()
	return true
end

-- The master looter hands out an item. how: "award" (from a roll), "pick", "de"
-- (to the disenchanter, without a +1) or "keep" (to themselves, logged later).
-- Logged with a +1 of `kind` when plusOne, without one otherwise.
function Session.give(e, to, kind, plusOne, how)
	if not Session.isLootMaster() or not e or e.done or not to then return false end
	if e.rolls and e.rolls.open then
		ns.print(("Rolls are still open for %s. Stop them first."):format(e.link))
		return false
	end
	if e.state == "giving" then
		ns.print(("PlusOne is already handing out %s."):format(e.link))
		return false
	end
	if e.state == "kept" then
		if how == "keep" then return false end
		-- It's in our bags already: it goes by trade.
		if to ~= ns.myKey() then ns.Trade.queue(e.link, to, nameOf(to)) end
		finish(e, to, kind, plusOne, how)
		return true
	end
	if e.state == "gone" then return false end
	if e.state == "waiting" and e.decision and e.decision.sent then
		ns.print(("PlusOne isn't sure %s reached %s yet. Loot the corpse again to check, or right-click the item in the loot window."):format(e.link, nameOf(e.decision.to)))
		return false
	end
	if not Session.masterLoot() then
		ns.print("You're not the master looter, so PlusOne can't hand out loot.")
		return false
	end
	e.decision = { to = to, kind = kind, plusOne = plusOne, how = how }
	return handOut(e)
end

-- PlusOne couldn't see whether a hand-out went through (the loot window closed
-- first, and it was the corpse's last item): the master looter says.
function Session.unsure(e)
	return e ~= nil and e.state == "waiting" and e.decision ~= nil and e.decision.sent == true
end

function Session.confirm(e, wentThrough)
	if not Session.isLootMaster() or not Session.unsure(e) then return false end
	local d = e.decision
	if wentThrough then
		finish(e, d.to, d.kind, d.plusOne, d.how)
	else
		e.decision = nil
		e.state = "rolled"
		changed()
	end
	return true
end

-- Take it ourselves for now, to roll and trade later.
function Session.keep(e)
	if not e or e.state == "kept" then return false end
	return Session.give(e, ns.myKey(), nil, false, "keep")
end

-- Roll it off with PlusOne: raid warning, timer (counted down at the end), then the
-- loot window ranks the rolls and the raid is told who's first.
function Session.roll(e, seconds)
	if not Session.isLootMaster() or not e or e.done or e.state == "giving" or e.state == "gone" then return false end
	local busy = Session.rolling()
	if busy then
		if busy ~= e then ns.print(("Rolls are still open for %s. Stop them first."):format(busy.link)) end
		return false
	end
	seconds = math.max(5, math.floor(seconds or ns.db.settings.rollSeconds or 30))
	-- Always a fresh roll: Rolls.start would keep an open one for the same item.
	if ns.Rolls.session and ns.Rolls.session.open then ns.Rolls.stop() end
	local s = ns.Rolls.start(e.link, "plusone")
	s.lootKey = e.key
	e.rolls, e.plus = s, nil
	if e.state ~= "kept" then e.state = "rolling" end
	e.decision = nil
	startRollTimers(e, seconds)
	ns.Rolls.announce(e.link, seconds)
	if ns.LootWindow then ns.LootWindow.select(e) end
	changed()
	return true
end

-- End the rolls now ("Stop your rolls!").
function Session.stopRoll(e)
	if not Session.isLootMaster() or not e then return false end
	return endRoll(e)
end

-- A tie for first: only the tied players roll again. Their PlusOne opens the roll
-- buttons for it; the reroll decides between them.
function Session.rerollTie(e)
	if not Session.isLootMaster() or not e or e.done or e.state == "giving" then return false end
	local s = e.rolls
	if not s or s.open then return false end
	local busy = Session.rolling()
	if busy then
		ns.print(("Rolls are still open for %s. Stop them first."):format(busy.link))
		return false
	end
	local keys = ns.Rolls.tiedKeys(Session.ranked(e))
	if #keys < 2 then return false end
	s.reroll = {}
	local names = {}
	for _, key in ipairs(keys) do
		local r = s.rolls[key]
		s.reroll[key] = true
		r.reroll, r.forfeit = nil, nil
		names[#names + 1] = r.name
	end
	s.open, s.started = true, GetTime()
	ns.Rolls.session = s
	if e.state ~= "kept" then e.state = "rolling" end
	startRollTimers(e, REROLL_SECONDS)
	ns.Rolls.say(("Tie on %s: %s, roll again (%d seconds)."):format(e.link, table.concat(names, ", "), REROLL_SECONDS), true)
	local kind = s.rolls[keys[1]].kind or "M"
	for _, key in ipairs(keys) do
		local unit = unitOf(key)
		if unit and key ~= ns.myKey() then
			send("T", table.concat({ e.itemID or 0, REROLL_SECONDS, kind }, "~"), "WHISPER", ns.unitName(unit))
		end
	end
	ns.fire("PLUSONE_ROLLS", "reroll")
	changed()
	return true
end

-- Raiders: tell the loot master we pass on the item up now.
function Session.sendPass(itemID)
	if not session or session.ml == ns.myKey() or not itemID then return false end
	local unit = unitOf(session.ml)
	local target = (unit and ns.unitName(unit)) or session.whisper
	if not target then return false end
	send("R", tostring(itemID), "WHISPER", target)
	return true
end

function Session.setDisenchanter(key)
	if not Session.isLootMaster() then return false end
	if key and not unitOf(key) then
		ns.print(("%s isn't in the group."):format(nameOf(key)))
		return false
	end
	session.de = key
	if key then ns.db.settings.lastDE = key end
	announce()
	if key then ns.print(("Disenchanter: %s."):format(nameOf(key))) end
	changed()
	return true
end

---------------------------------------------------------------------- taken without PlusOne

-- Loot messages lately: who received which item. They tell us who took an item that
-- left a corpse without PlusOne.
local received = {}

local function whoReceived(e)
	local now = GetTime()
	for i = #received, 1, -1 do
		local r = received[i]
		if now - r.at > 10 then break end
		if not r.used and e.link and r.link:find(e.link, 1, true) then
			r.used = true
			return r.key
		end
	end
	return nil
end

-- An item left the corpse without PlusOne. Looted by the master looter: it's in their
-- bags, not awarded, to roll and award later (it goes by trade). Anyone else: handed
-- out without PlusOne, not logged. The loot message can come a moment after the slot
-- empties, so wait for it a little.
local function decideTaken(e, final)
	if not e.taking then return end
	local who = whoReceived(e)
	if not who and final and ns.Trade.findInBags(e.itemID, {}) then who = ns.myKey() end
	if who == ns.myKey() then
		e.taking = nil
		e.state, e.keptAt, e.decision = "kept", ns.now(), nil
		ns.print(("%s is in your bags, not awarded yet: roll it and award it when you like (it goes by trade)."):format(e.link))
		changed()
	elseif who or final then
		e.taking = nil
		closeRollsQuietly(e)
		e.state, e.done, e.decision, e.given = "gone", true, nil, who
		ns.print(("%s was handed out without PlusOne%s, so it isn't in the loot log."):format(e.link,
			who and (" (to " .. nameOf(who) .. ")") or ""))
		changed()
	end
end

local function tookOutside(e)
	if e.taking then return end
	e.slot, e.taking = nil, true
	decideTaken(e, false)
	if e.taking then ns.after(2, function() decideTaken(e, true) end) end
end

---------------------------------------------------------------------- the loot window

-- Match the open loot window against our list: new epics are added, items that
-- left a corpse we're looking at without PlusOne are marked, and items that were
-- decided on are handed out.
local function scan()
	if not Session.isLootMaster() or not GetNumLootItems or not Session.masterLoot() then return end
	lootOpen = true
	for _, e in ipairs(items) do e.slot = nil end
	local minQuality = lootThreshold()
	local seen = {}       -- corpses in this window
	local added = false
	for slot = 1, (GetNumLootItems() or 0) do
		local link = GetLootSlotLink(slot)
		local quality = link and slotQuality(slot)
		if link and quality and quality >= minQuality then
			local guid = slotSource(slot)
			seen[guid] = true
			local match
			for _, e in ipairs(items) do
				if not e.slot and e.guid == guid and e.link == link and onCorpse(e) then match = e break end
			end
			if not match then
				match = {
					key = ns.randomId(8), guid = guid, link = link, itemID = ns.Rolls.itemIDFromLink(link),
					state = "corpse", at = ns.now(),
				}
				items[#items + 1] = match
				added = true
			end
			match.slot = slot
		end
	end
	-- Gone from a corpse we can see.
	for _, e in ipairs(items) do
		if not e.slot and seen[e.guid] and onCorpse(e) and e.state ~= "giving" and not e.taking then
			if e.decision and e.decision.sent then
				-- We gave it, and it's gone: it went through.
				local d = e.decision
				finish(e, d.to, d.kind, d.plusOne, d.how)
			else
				tookOutside(e)
			end
		end
	end
	changed()
	if added and ns.LootWindow then ns.LootWindow.show() end
	for _, e in ipairs(items) do
		if e.state == "waiting" and e.decision and e.slot then handOut(e) end
	end
end

local function lootClosed()
	lootOpen = false
	for _, e in ipairs(items) do e.slot = nil end
end

local function slotCleared(slot)
	slot = tonumber(slot)
	if not slot or not Session.isLootMaster() then return end
	local h = handouts[slot]
	if h then succeeded(h) return end
	for _, e in ipairs(items) do
		if e.slot == slot and onCorpse(e) then
			tookOutside(e)
			return
		end
	end
end

local function uiError(_, message)
	if not next(handouts) then return end
	local why = lootError(message)
	if not why then return end
	local oldest
	for _, h in pairs(handouts) do
		if not oldest or h.order < oldest.order then oldest = h end
	end
	if oldest then failed(oldest, why) end
end

---------------------------------------------------------------------- starting and ending

-- Group members who aren't in the guild.
function Session.outsiders()
	local out = {}
	for key in pairs(ns.Guild.groupKeys()) do
		if not ns.Guild.members[key] then out[#out + 1] = nameOf(key) end
	end
	table.sort(out)
	return out
end

-- Someone won an item that's still on the corpse: awarded, but the corpse hasn't been
-- looted since (we were away from it), or rolled with a clear winner but not awarded.
-- Returns who won it and which.
local function wonButNotHandedOut(e)
	if e.done or e.taking or e.state == "kept" or e.state == "giving" then return nil end
	if e.state == "waiting" and e.decision and not e.decision.sent then return e.decision.to, "loot" end
	if e.state == "rolled" and e.rolls and not e.rolls.open then
		local list = Session.ranked(e)
		if list[1] and list[1].kind and not ns.Rolls.tiedForFirst(list) then return list[1].key, "award" end
	end
	return nil
end

-- Tell the loot master (on their screen, with the raid warning sound) about items won
-- but still on the corpse, after a minute and then every two minutes.
local function remind()
	if not Session.isLootMaster() then return end
	local now = GetTime()
	for _, e in ipairs(items) do
		local who, why = wonButNotHandedOut(e)
		if not who then
			e.remindAt = nil
		elseif not e.remindAt then
			e.remindAt = now + REMIND_AFTER
		elseif now >= e.remindAt then
			e.remindAt = now + REMIND_EVERY
			local text = why == "loot"
				and ("%s won %s, but it's still on the corpse: loot it to hand it out!"):format(nameOf(who), e.link)
				or ("%s won %s, but you haven't awarded it yet!"):format(nameOf(who), e.link)
			ns.print("|cffff8800" .. text .. "|r")
			if RaidNotice_AddMessage and RaidWarningFrame then
				RaidNotice_AddMessage(RaidWarningFrame, text, (ChatTypeInfo and ChatTypeInfo.RAID_WARNING) or { r = 1, g = 0.5, b = 0 })
			end
			if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then PlaySound(SOUNDKIT.RAID_WARNING) end
		end
	end
end
Session.remind = remind

local function begin(deKey, saved)
	session = {
		id = saved and saved.id or ns.randomId(10), ml = ns.myKey(), mlName = ns.myName(), de = deKey,
		started = saved and saved.started or ns.now(),
	}
	items, handouts, lootOpen = {}, {}, false
	if saved and type(saved.items) == "table" then
		for _, x in ipairs(saved.items) do
			if type(x) == "table" and x.key and x.link then
				local e = {}
				for _, f in ipairs(SAVED) do e[f] = x[f] end
				if type(x.decision) == "table" then e.decision = x.decision end
				if e.state == "giving" then e.state = "waiting" end
				if e.state == "rolling" then e.state = "rolled" end
				items[#items + 1] = e
			end
		end
	end
	if remindTicker then remindTicker:Cancel() end
	remindTicker = ns.every(10, remind)
	announce()
end

-- Start a session. deKey: the disenchanter, optional.
function Session.start(deKey)
	if session then
		ns.print(Session.isLootMaster() and "Your loot session is already running." or
			("%s's loot session is running."):format(nameOf(session.ml)))
		return false
	end
	if not ns.Ledger.ready() then ns.print("Your guild hasn't loaded yet.") return false end
	if not ns.iAmEditor() then ns.print("Only those who can change +1s can run a loot session.") return false end
	if not ns.inGroup() then ns.print("You need to be in a group.") return false end
	local outsiders = Session.outsiders()
	if #outsiders > 0 then
		ns.print(("Loot sessions are for guild groups only. Not in the guild: %s. Use Gargul for this group."):format(table.concat(outsiders, ", ")))
		return false
	end
	if not Session.masterLoot() then
		local leader = UnitIsGroupLeader and UnitIsGroupLeader("player")
		if leader and C_PartyInfo and C_PartyInfo.SetLootMethod then
			ns.print("Making you the master looter first...")
			C_PartyInfo.SetLootMethod((Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter) or 2, ns.myName())
			ns.after(1.5, function()
				if Session.masterLoot() then
					Session.start(deKey)
				else
					ns.print("The game didn't make you the master looter. Set it from your portrait's menu, then try again.")
				end
			end)
		else
			ns.print("Loot sessions need master loot with you as the master looter. Ask the group leader to set it.")
		end
		return false
	end
	if deKey and not unitOf(deKey) then deKey = nil end
	deKey = deKey or Session.rememberedDE()
	if deKey then ns.db.settings.lastDE = deKey end
	begin(deKey)
	ns.print("Loot session started. Loot a corpse: its items show up in the PlusOne loot window.")
	if ns.inRaid() then
		ns.print(ns.canRaidWarn() and "Roll calls go out as raid warnings." or
			"|cffff8800Roll calls go to raid chat, not raid warnings: you're not raid lead or assist.|r")
	end
	if not deKey then ns.print("No disenchanter picked yet: pick one in the loot window.") end
	-- Make sure we rank rolls on the newest +1s: compare with everyone in the raid.
	ns.Sync.checkGroup()
	if not ns.Raid.known() then ns.Raid.ask() end
	changed()
	return true
end

function Session.stop()
	if not session then return false end
	if not Session.isLootMaster() then
		ns.print("Only the loot master can end the loot session.")
		return false
	end
	local dist = groupChannel()
	if dist then send("X", session.id, dist) end
	endSession("Loot session ended.")
	return true
end

---------------------------------------------------------------------- messages and events

-- The loot master: a raider passed on the item up now.
local function onPass(rest, skey)
	if not Session.isLootMaster() or not unitOf(skey) then return end
	local e = Session.rolling()
	if e and e.itemID and e.itemID == tonumber(rest) then ns.Rolls.pass(skey, e.rolls) end
end

-- A raider: the loot master stopped the rolls.
local function onRollsClosed(rest, skey)
	if not session or skey ~= session.ml or skey == ns.myKey() then return end
	if ns.RollPopup then ns.RollPopup.rollsClosed(tonumber(rest)) end
end

-- A raider: we tied for first, roll again.
local function onReroll(rest, skey)
	if not session or skey ~= session.ml or skey == ns.myKey() then return end
	local itemID, seconds, kind = rest:match("^(%d+)~(%d+)~([MO])$")
	itemID, seconds = tonumber(itemID), tonumber(seconds)
	if itemID and itemID > 0 and ns.RollPopup then ns.RollPopup.reroll(itemID, seconds, kind) end
end

function Session.onMessage(kind, rest, sender, skey, dist)
	if kind == "S" then
		if dist == "RAID" or dist == "PARTY" or dist == "WHISPER" then onStart(rest, sender, skey) end
	elseif kind == "X" then
		onEnd(rest, skey)
	elseif kind == "Z" then
		onRollsClosed(rest, skey)
	elseif kind == "R" and dist == "WHISPER" then
		onPass(rest, skey)
	elseif kind == "T" and dist == "WHISPER" then
		onReroll(rest, skey)
	end
end

ns.on("LOOT_READY", scan)
ns.on("LOOT_OPENED", scan)
ns.on("LOOT_CLOSED", lootClosed)
ns.on("LOOT_SLOT_CLEARED", slotCleared)
ns.on("UI_ERROR_MESSAGE", uiError)

-- "Rai Der receives loot: [item]." also tells us a hand-out went through.
local receivePattern
local function buildReceivePattern()
	local fmt = LOOT_ITEM or "%s receives loot: %s."
	fmt = fmt:gsub("%%%d%$s", "\1"):gsub("%%s", "\1")
	local p = fmt:gsub("[%%%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("\1", "(.+)")
	return "^" .. p .. "$"
end

ns.on("CHAT_MSG_LOOT", function(msg)
	if not Session.isLootMaster() or not ns.readable(msg) then return end
	receivePattern = receivePattern or buildReceivePattern()
	local who, link = msg:match(receivePattern)
	local key = who and ns.key(who)
	if not key and LOOT_ITEM_SELF then
		local selfPattern = "^" .. LOOT_ITEM_SELF:gsub("[%%%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%%%s", "(.+)") .. "$"
		link = msg:match(selfPattern)
		if link then key = ns.myKey() end
	end
	if not key or not link then return end
	for _, h in pairs(handouts) do
		if h.to == key and h.e.link and link:find(h.e.link, 1, true) then succeeded(h) return end
	end
	-- Late, after the loot window closed.
	for _, e in ipairs(items) do
		local d = e.decision
		if e.state == "waiting" and d and d.sent and d.to == key and link:find(e.link, 1, true) then
			finish(e, d.to, d.kind, d.plusOne, d.how)
			return
		end
	end
	-- Someone took it without PlusOne: who decides whether it's in our bags.
	received[#received + 1] = { key = key, link = link, at = GetTime() }
	while #received > 40 do table.remove(received, 1) end
	for _, e in ipairs(items) do
		if e.taking then decideTaken(e, false) end
	end
end)

local function stillMasterLooter()
	if not session or not Session.isLootMaster() then return end
	if not ns.inGroup() then return end
	if not Session.masterLoot() then
		local dist = groupChannel()
		if dist then send("X", session.id, dist) end
		endSession("You're not the master looter any more, so the loot session ended.")
	end
end

ns.on("PARTY_LOOT_METHOD_CHANGED", function()
	-- The loot method can lag behind its event: look a moment later.
	ns.after(1, stillMasterLooter)
end)

ns.on("GROUP_ROSTER_UPDATE", function()
	if not session then return end
	if not ns.inGroup() then
		endSession("You left the group, so the loot session ended.")
		return
	end
	if Session.isLootMaster() then
		announceSoon()   -- newcomers learn about the session
		ns.fire("PLUSONE_SESSION")
	elseif not unitOf(session.ml) then
		endSession(("%s left the group, so the loot session ended."):format(session.mlName or "The loot master"))
	end
end)

ns.on("GROUP_LEFT", function()
	if session then endSession("You left the group, so the loot session ended.") end
end)

-- After a reload: pick the session up again while we're still in the group.
ns.on("PLUSONE_GUILD_READY", function()
	local s = ns.db and ns.db.session
	if session or type(s) ~= "table" or not s.id then return end
	if ns.now() - (s.at or 0) > 6 * 3600 then ns.db.session = nil return end
	ns.after(3, function()
		if session then return end
		if not ns.inGroup() then ns.db.session = nil return end
		if s.ml == ns.myKey() then
			if not Session.masterLoot() then ns.db.session = nil return end
			begin(s.de, s)
			ns.print("Your loot session is still running.")
			ns.Sync.checkGroup()
			changed()
		elseif unitOf(s.ml) then
			session = { id = s.id, ml = s.ml, mlName = s.mlName, de = s.de, started = s.started }
			changed()
		else
			ns.db.session = nil
		end
	end)
end)
