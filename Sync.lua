-- Keeping every member's ledger the same, and the actions that change it.
--
-- New entries go out straight away on GUILD (and RAID), and by whisper to online
-- officers. Anyone who was offline catches up when they log in: they say hello with a
-- digest of their ledger (on GUILD, and by whisper to one online officer), one member
-- whose digest differs claims them, and the two swap the weeks that don't match by
-- whisper. The whispers mean officers stay in sync even if guild addon messages don't
-- get through.
--
-- Message kinds: H hello, C claim, W week digests, Q week request, E entries,
-- P ping, O pong, M this raid counts +1s or not, N what did this raid decide?
-- L wishlists, J which wishlists I have, K send me your wishlists (Wishlist.lua).
-- S X loot sessions (LootSession.lua). Every payload starts with a guild tag so other guilds' data in the
-- same raid is ignored.

local _, ns = ...

local Sync = {}
ns.Sync = Sync

local Ledger, Comm, Guild = ns.Ledger, ns.Comm, ns.Guild

local HELLO_EVERY = 20 * 60
local EXCHANGE_COOLDOWN = 90
local BATCH_BYTES = 6000

Sync.peers = {}       -- key -> { name, ver, n, h, editor, seen }
Sync.lastHello = nil
Sync.lastExchange = nil

local tag
local offers = {}     -- key -> timer: we'll sync with them unless someone else claims first
local claimed = {}    -- key -> GetTime() someone claimed them
local exchanged = {}  -- key -> GetTime() of our last exchange
local pending = {}    -- id -> { e, sender } waiting until we can tell the author is an officer
local pendingCount = 0
local who
local nextHelloAt

local function send(kind, rest, dist, target)
	if not tag then return false end
	return Comm.send(kind, tag .. "~" .. rest, dist, target)
end
Sync.send = send
Sync.send = send

local function myDigest()
	local n, h = Ledger.digest()
	return n, ns.base36(h)
end

-- Officers who are online right now, not counting me.
local function onlineEditors()
	local out = {}
	local me = ns.myKey()
	for key, m in pairs(Guild.members) do
		if m.online and key ~= me and ns.isEditor(key) then out[#out + 1] = m.name end
	end
	table.sort(out)
	return out
end
Sync.onlineEditors = onlineEditors

---------------------------------------------------------------------- trust

-- Entries count when their author is an officer, or when an officer passes them on
-- (that covers entries from officers who have since left or been demoted).
local function acceptable(e, senderKey)
	local author = ns.key(e.by)
	if e.ty == "C" then
		return ns.canConfigure(author) or ns.canConfigure(senderKey)
	end
	return ns.isEditor(author) or ns.isEditor(senderKey)
end
Sync.acceptable = acceptable

local function retryPending()
	local added = 0
	local progress = true
	while progress and pendingCount > 0 do
		progress = false
		for id, p in pairs(pending) do
			if Ledger.has(id) then
				pending[id] = nil
				pendingCount = pendingCount - 1
			elseif acceptable(p.e, p.sender) then
				if Ledger.insert(p.e) then added = added + 1 end
				pending[id] = nil
				pendingCount = pendingCount - 1
				progress = true
			end
		end
	end
	return added
end

local helloAfterSync

-- After catching up from someone, say hello again a bit later so anyone else who is
-- missing something notices too.
local function helloLater()
	if helloAfterSync then return end
	helloAfterSync = ns.after(30 + math.random() * 30, function()
		helloAfterSync = nil
		Sync.hello()
	end)
end

local function takeEntries(text, senderKey, dist)
	local added = 0
	for line in text:gmatch("[^\n]+") do
		local e = Ledger.decode(line)
		if e and not Ledger.has(e.id) then
			if acceptable(e, senderKey) then
				if Ledger.insert(e) then added = added + 1 end
			elseif not pending[e.id] and pendingCount < 3000 then
				pending[e.id] = { e = e, sender = senderKey }
				pendingCount = pendingCount + 1
			end
		end
	end
	if added > 0 then
		retryPending()
		ns.fire("PLUSONE_LEDGER_CHANGED")
		if dist == "WHISPER" then helloLater() end
	end
	return added
end
Sync.takeEntries = takeEntries

-- This guild's tag (nil before the guild has loaded).
function Sync.tag()
	return tag
end

function Sync.pendingCount()
	return pendingCount
end

---------------------------------------------------------------------- hello & exchange

function Sync.hello()
	if not tag or not Ledger.ready() then return end
	local n, h = myDigest()
	local payload = table.concat({ ns.PROTOCOL, (ns.VERSION:gsub("~", "-")), n, h, ns.iAmEditor() and 1 or 0 }, "~")
	send("H", payload, "GUILD")
	-- And straight to one online officer, in case guild addon messages don't arrive.
	local editors = onlineEditors()
	if #editors > 0 then send("H", payload, "WHISPER", editors[math.random(#editors)]) end
	Sync.lastHello = GetTime()
	nextHelloAt = GetTime() + HELLO_EVERY + math.random(0, 300)
end

local function weekList()
	local parts = {}
	for w, info in pairs(Ledger.weeks()) do
		parts[#parts + 1] = ("%s:%d:%s"):format(ns.base36(w), info.n, ns.base36(info.h))
	end
	table.sort(parts)
	return table.concat(parts, ",")
end

function Sync.startExchange(name, key)
	exchanged[key] = GetTime()
	Sync.lastExchange = GetTime()
	send("W", weekList(), "WHISPER", name)
end

local function sendWeeks(weeks, target)
	local batch, size = {}, 0
	local function flush()
		if #batch > 0 then
			send("E", table.concat(batch, "\n"), "WHISPER", target)
			batch, size = {}, 0
		end
	end
	for _, w in ipairs(weeks) do
		for _, line in ipairs(Ledger.encodedInWeek(w)) do
			if size + #line + 1 > BATCH_BYTES then flush() end
			batch[#batch + 1] = line
			size = size + #line + 1
		end
	end
	flush()
end

local noticed = {}
-- Someone runs a PlusOne that can't sync with ours: say so once per session.
function Sync.versionNotice(proto, sender, ver)
	local newer = proto > ns.PROTOCOL
	if noticed[newer] then return end
	noticed[newer] = true
	if newer then
		ns.print(("%s has a newer PlusOne (%s). Update yours to keep in sync with them."):format(sender, ver))
	else
		ns.print(("%s has an older PlusOne (%s) that can't sync with yours. They need to update."):format(sender, ver))
	end
end

local function onHello(rest, sender, skey, dist)
	local proto, ver, n, h, ed = rest:match("^(%d+)~([^~]*)~(%d+)~([0-9a-z]+)~([01])$")
	if not proto then return end
	n = tonumber(n)
	Sync.peers[skey] = { name = sender, ver = ver, n = n, h = h, editor = ed == "1", seen = GetTime() }
	ns.fire("PLUSONE_PEERS")
	if tonumber(proto) ~= ns.PROTOCOL then
		Sync.versionNotice(tonumber(proto) or 0, sender, ver)
		return
	end
	if not Ledger.ready() then return end
	local myN, myH = myDigest()
	if n == myN and h == myH then
		ns.cancel(offers[skey])
		offers[skey] = nil
		return
	end
	if exchanged[skey] and GetTime() - exchanged[skey] < EXCHANGE_COOLDOWN then return end
	if dist == "WHISPER" then
		-- They picked us: sync with them now and tell the guild so nobody else does.
		ns.cancel(offers[skey])
		offers[skey] = nil
		send("C", skey, "GUILD")
		Sync.startExchange(sender, skey)
		return
	end
	if offers[skey] then return end
	offers[skey] = ns.after(1 + math.random() * 6, function()
		offers[skey] = nil
		if claimed[skey] and GetTime() - claimed[skey] < 30 then return end
		send("C", skey, "GUILD")
		Sync.startExchange(sender, skey)
	end)
end

local function onClaim(target)
	claimed[target] = GetTime()
	if offers[target] then
		ns.cancel(offers[target])
		offers[target] = nil
	end
end

local function onWeeks(rest, sender, skey)
	exchanged[skey] = GetTime()
	Sync.lastExchange = GetTime()
	local theirs = {}
	for w36, n, h36 in rest:gmatch("([0-9a-z]+):(%d+):([0-9a-z]+)") do
		local w = ns.unbase36(w36)
		if w then theirs[w] = { n = tonumber(n), h = h36 } end
	end
	local mine = Ledger.weeks()
	local push, ask = {}, {}
	for w, info in pairs(mine) do
		local t = theirs[w]
		if not t or t.n ~= info.n or t.h ~= ns.base36(info.h) then push[#push + 1] = w end
	end
	for w, t in pairs(theirs) do
		local m = mine[w]
		if not m or m.n ~= t.n or ns.base36(m.h) ~= t.h then ask[#ask + 1] = ns.base36(w) end
	end
	table.sort(push)
	table.sort(ask)
	if #push > 0 then sendWeeks(push, sender) end
	if #ask > 0 then send("Q", table.concat(ask, ","), "WHISPER", sender) end
end

local function onRequest(rest, sender)
	local weeks = {}
	for w36 in rest:gmatch("[0-9a-z]+") do
		local w = ns.unbase36(w36)
		if w then weeks[#weeks + 1] = w end
	end
	sendWeeks(weeks, sender)
end

---------------------------------------------------------------------- who has it

function Sync.who()
	if not tag then
		ns.print("You need to be in a guild for this.")
		return
	end
	who = { results = {} }
	send("P", "g", "GUILD")
	local asked = 0
	for key, m in pairs(Guild.members) do
		if m.online and key ~= ns.myKey() and asked < 80 then
			send("P", "w", "WHISPER", m.name)
			asked = asked + 1
		end
	end
	ns.print("Asking the guild who has PlusOne...")
	ns.after(12, function()
		local w = who
		who = nil
		if not w then return end
		local myN, myH = myDigest()
		local names, same, viaGuild = {}, 0, 0
		for _, r in pairs(w.results) do
			if r.viaGuild then viaGuild = viaGuild + 1 end
			local mark = ""
			if r.n == myN and r.h == myH then same = same + 1 else mark = " |cffff8800(different data)|r" end
			names[#names + 1] = ("%s %s%s%s"):format(r.name, r.ver, r.editor and " |cff4fc3f7officer|r" or "", mark)
		end
		table.sort(names)
		if #names == 0 then
			ns.print("Nobody else online answered. Either nobody else has PlusOne, or guild addon messages aren't getting through.")
			return
		end
		ns.print(("%d other member%s online %s PlusOne, %d with the same data as you:"):format(
			#names, #names == 1 and "" or "s", #names == 1 and "has" or "have", same))
		for _, line in ipairs(names) do ns.print("  " .. line) end
		if viaGuild == #names then
			ns.print("Guild addon messages work.")
		elseif viaGuild == 0 then
			ns.print("|cffff8800Guild addon messages didn't reach anyone.|r PlusOne keeps officers in sync by whisper instead, and everyone else catches up when they log in.")
		else
			ns.print(("Guild addon messages reached %d of them. The rest are kept in sync by whisper."):format(viaGuild))
		end
	end)
end

local function onPing(sender, via)
	via = (via == "g") and "g" or "w"
	ns.after(math.random() * 3, function()
		local n, h = myDigest()
		send("O", table.concat({ (ns.VERSION:gsub("~", "-")), n, h, ns.iAmEditor() and 1 or 0, via }, "~"), "WHISPER", sender)
	end)
end

local function onPong(rest, sender, skey)
	local ver, n, h, ed, via = rest:match("^([^~]*)~(%d+)~([0-9a-z]+)~([01])~?([gw]?)$")
	if not ver then return end
	local r = Sync.peers[skey] or {}
	r.name, r.ver, r.n, r.h, r.editor, r.seen = sender, ver, tonumber(n), h, ed == "1", GetTime()
	Sync.peers[skey] = r
	if who then
		local res = who.results[skey] or {}
		res.name, res.ver, res.n, res.h, res.editor = sender, ver, tonumber(n), h, ed == "1"
		if via == "g" then res.viaGuild = true end
		who.results[skey] = res
	end
	ns.fire("PLUSONE_PEERS")
end

---------------------------------------------------------------------- checking the group

-- Before loot is handed out: does everyone in the group with PlusOne have the same
-- data as us? Ask them (a ping to the raid; every 2.x and 3.x answers), sync with the
-- ones whose data differs (the biggest copies first), and ask again, up to three
-- times: what we pull from one raider the others may still lack. Syncing goes both
-- ways, so we get what they have and they get what we have.
local GROUP_WAIT = 6        -- seconds to wait for answers
local GROUP_SYNC_WAIT = 12  -- seconds to let the syncs finish before asking again
local GROUP_PARTNERS = 10   -- at most this many syncs at once; the rest catch up by hello
local GROUP_ROUNDS = 3
local groupCheck

function Sync.groupCheck()
	return groupCheck
end

function Sync.groupCheckNames()
	local names = {}
	for _, d in ipairs(groupCheck and groupCheck.differ or {}) do names[#names + 1] = d.name end
	return table.concat(names, ", ")
end

-- Group members who answered since `since`, with their data's digest.
local function groupAnswers(since)
	local out = {}
	for key in pairs(Guild.groupKeys()) do
		local p = Sync.peers[key]
		if key ~= ns.myKey() and p and p.seen and p.seen >= since and p.n then out[key] = p end
	end
	return out
end

function Sync.checkGroup()
	if not tag or not Ledger.ready() or not ns.inGroup() then return false end
	local dist = ns.inRaid() and "RAID" or "PARTY"
	local startN = Ledger.digest()
	local check = { state = "checking", differ = {}, partners = {}, answered = 0, gained = 0 }
	groupCheck = check
	ns.fire("PLUSONE_GROUP_CHECK")
	local function finish()
		check.state = "done"
		check.gained = math.max(0, (Ledger.digest()) - startN)
		check.at = ns.now()
		if check.gained > 0 then
			ns.print(("Got %d change%s from the raid that you didn't have."):format(check.gained, check.gained == 1 and "" or "s"))
		end
		if #check.differ > 0 then
			ns.print(("|cffff8800Your +1 data still differs from %s.|r If they made changes you haven't seen, press Sync now in the PlusOne window."):format(Sync.groupCheckNames()))
		elseif check.answered > 0 then
			ns.print(("Your +1 data matches the raid's (%d other%s with PlusOne)."):format(check.answered, check.answered == 1 and "" or "s"))
		end
		ns.fire("PLUSONE_GROUP_CHECK")
	end
	local function ask(round)
		local since = GetTime()
		send("P", "w", dist)
		ns.after(GROUP_WAIT, function()
			if groupCheck ~= check then return end
			local myN, myH = myDigest()
			local differ, answered = {}, 0
			for key, p in pairs(groupAnswers(since)) do
				answered = answered + 1
				if p.n ~= myN or p.h ~= myH then differ[#differ + 1] = { key = key, name = p.name, n = p.n } end
			end
			table.sort(differ, function(a, b)
				if a.n ~= b.n then return a.n > b.n end
				return a.key < b.key
			end)
			check.answered = answered
			check.differ = differ
			if #differ == 0 or round == GROUP_ROUNDS then finish() return end
			check.state = "syncing"
			check.partners = {}
			for i = 1, math.min(GROUP_PARTNERS, #differ) do
				local d = differ[i]
				check.partners[#check.partners + 1] = d.name
				ns.after((i - 1) * 0.5, function() Sync.startExchange(d.name, d.key) end)
			end
			ns.fire("PLUSONE_GROUP_CHECK")
			ns.after(GROUP_SYNC_WAIT, function()
				if groupCheck == check then ask(round + 1) end
			end)
		end)
	end
	ask(1)
	return true
end

-- Someone on the "differs" list caught up later (their next hello says so): drop them.
local function recheckDiffer()
	local check = groupCheck
	if not check or check.state ~= "done" or #check.differ == 0 then return end
	local myN, myH = myDigest()
	local still = {}
	for _, d in ipairs(check.differ) do
		local p = Sync.peers[d.key]
		if not (p and p.n == myN and p.h == myH) then still[#still + 1] = d end
	end
	if #still ~= #check.differ then
		check.differ = still
		ns.fire("PLUSONE_GROUP_CHECK")
	end
end
ns.on("PLUSONE_PEERS", recheckDiffer)

---------------------------------------------------------------------- receiving

Comm.setHandler(function(kind, payload, sender, dist)
	local t, rest = payload:match("^([0-9a-z]+)~(.*)$")
	if not tag or t ~= tag or not Ledger.ready() then return end
	local skey = ns.key(sender)
	if not skey then return end
	if kind == "E" then
		takeEntries(rest, skey, dist)
	elseif kind == "H" then
		onHello(rest, sender, skey, dist)
	elseif kind == "C" then
		onClaim(rest)
	elseif kind == "W" and dist == "WHISPER" then
		onWeeks(rest, sender, skey)
	elseif kind == "Q" and dist == "WHISPER" then
		onRequest(rest, sender)
	elseif kind == "P" then
		onPing(sender, rest)
	elseif kind == "O" and dist == "WHISPER" then
		onPong(rest, sender, skey)
	elseif kind == "M" then
		ns.Raid.onMode(rest, sender, dist)
	elseif kind == "N" then
		ns.Raid.onQuery(sender, dist)
	elseif kind == "L" or kind == "J" or kind == "K" then
		ns.Wishlist.onMessage(kind, rest, sender, skey, dist)
	elseif kind == "S" or kind == "X" or kind == "R" or kind == "T" or kind == "Z" then
		ns.Session.onMessage(kind, rest, sender, skey, dist)
	end
end)

function Sync.broadcast(e)
	local line = Ledger.encode(e)
	send("E", line, "GUILD")
	local group = {}
	if ns.inRaid() then
		send("E", line, "RAID")
		group = Guild.groupKeys()
	elseif ns.inGroup() then
		send("E", line, "PARTY")
		group = Guild.groupKeys()
	end
	-- Officers outside the group also get it by whisper, so officers don't depend on
	-- guild addon messages.
	for _, name in ipairs(onlineEditors()) do
		if not group[ns.key(name)] then send("E", line, "WHISPER", name) end
	end
end

function Sync.tag()
	return tag
end

---------------------------------------------------------------------- actions

local Actions = {}
ns.Actions = Actions

local function chat(msg)
	local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	if fn then pcall(fn, msg, "RAID") end
end

local function announce(e, opts)
	if opts.silent or e.d == 0 or e.x or not ns.db.settings.announce or ns.quietChat() then return end
	if not ns.inRaid() or ns.lockdown() then return end
	local ms, os = Ledger.counts(ns.key(e.p))
	local item = e.i and ns.itemLink(e.i)
	local change = ("%s %s%d"):format(ns.kindLabel(e.k), e.d > 0 and "+" or "", e.d)
	chat(("%s %s%s. Now MS +%d / OS +%d"):format(e.p, change, item and (" for " .. item) or "", ms, os))
end

local function commit(e)
	if not Ledger.insert(e) then return false end
	Sync.broadcast(e)
	ns.fire("PLUSONE_LEDGER_CHANGED")
	return true
end

-- Give (or take back) +1s. opts: itemID, note, id, gargul, silent
function Actions.adjust(name, kind, delta, opts)
	opts = opts or {}
	if not Ledger.ready() then ns.print("Your guild hasn't loaded yet.") return nil end
	if not ns.iAmEditor() then ns.print("Only officers can change +1s.") return nil end
	-- Only guild members get +1s and items. Taking +1s off still works, for anyone who has some.
	if type(delta) == "number" and (delta > 0 or opts.itemID) and not Guild.has(ns.key(name)) then
		ns.print(("%s isn't in the guild."):format(ns.displayName(name) or tostring(name)))
		return nil
	end
	local e = {
		ty = "A", id = opts.id or Ledger.newId(), t = ns.now(), by = ns.myName(),
		p = ns.displayName(name), k = kind, d = delta, i = opts.itemID, g = opts.gargul,
		x = opts.received and ns.base36(math.floor(opts.received)) or nil,
		n = opts.note and opts.note ~= "" and Ledger.clean(opts.note, 160) or nil,
	}
	if not Ledger.validate(e) then ns.print("That change doesn't look right, nothing was saved.") return nil end
	if not commit(e) then return nil end
	announce(e, opts)
	return e
end

-- An item that went to the disenchanter: logged, never with a +1, marked "de".
function Actions.disenchant(name, itemID)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then return nil end
	return Actions.adjust(name, "O", 0, { itemID = itemID, gargul = "de", note = "Disenchanted", silent = true })
end

-- An item received, for a raid now or in the past. plusOne: whether it counts as a +1.
-- received: when it was received (nil = now).
function Actions.addItem(name, itemID, kind, plusOne, received, note)
	itemID = tonumber(itemID)
	if not itemID or itemID <= 0 then ns.print("That isn't an item.") return nil end
	if kind ~= "M" and kind ~= "O" then return nil end
	if received and received > ns.now() + 60 then ns.print("That date is in the future.") return nil end
	if received and ns.now() - received < 3600 then received = nil end
	return Actions.adjust(name, kind, plusOne and 1 or 0, { itemID = itemID, received = received, note = note })
end

-- Make an item entry count as a +1, or not. The old entry is undone and a new one
-- takes its place, so the change shows in History. kind: also switch it to MS ("M")
-- or OS ("O"). loud: announce it in raid chat like any other +1.
function Actions.setPlusOne(id, plusOne, kind, loud)
	if not ns.iAmEditor() then ns.print("Only officers can change +1s.") return nil end
	local e = Ledger.get(id)
	if not e or e.ty ~= "A" or not e.i or not Ledger.isLive(id) then return nil end
	kind = kind or e.k
	if (e.d > 0) == (plusOne and true or false) and e.k == kind then return e end
	if not Guild.has(ns.key(e.p)) then
		ns.print(("%s isn't in the guild any more, so this can't be changed. You can still undo it."):format(e.p))
		return nil
	end
	local why = plusOne and ("counted as " .. (kind == "O" and "an OS" or "an MS") .. " +1") or "no +1 for this item"
	-- Keep when the item was received, unless that was just now (then it's announced).
	local received = Ledger.received(e)
	if loud and received and ns.now() - received < 3600 then received = nil end
	if not Actions.undo(id, why) then return nil end
	return Actions.adjust(e.p, kind, plusOne and 1 or 0, {
		itemID = e.i, gargul = e.g, received = received, note = e.n, silent = not loud,
	})
end

function Actions.undo(id, note)
	if not ns.iAmEditor() then ns.print("Only officers can undo entries.") return nil end
	local target = Ledger.get(id)
	if not target or (target.ty ~= "A" and target.ty ~= "R") then return nil end
	if not Ledger.isLive(id) then return nil end
	local e = { ty = "V", id = Ledger.newId(), t = ns.now(), by = ns.myName(), x = id,
		n = note and note ~= "" and Ledger.clean(note, 160) or nil }
	if commit(e) then return e end
	return nil
end

function Actions.reset(kind, note)
	if not ns.iAmEditor() then ns.print("Only officers can reset +1s.") return nil end
	local e = { ty = "R", id = Ledger.newId(), t = ns.now(), by = ns.myName(), k = kind,
		n = note and note ~= "" and Ledger.clean(note, 160) or nil }
	if commit(e) then
		ns.print(("%s +1s reset for everyone."):format(ns.kindLabel(kind)))
		return e
	end
	return nil
end

function Actions.saveConfig(cfg)
	if not ns.iCanConfigure() then ns.print("Only officer ranks can change guild settings.") return nil end
	local myRank = Guild.rankOf(ns.myKey())
	if myRank and myRank > 0 and cfg.rank < myRank then
		ns.print("You can't set the officer rank above your own rank.")
		return nil
	end
	local e = { ty = "C", id = Ledger.newId(), t = ns.now(), by = ns.myName(), n = Ledger.encodeConfig(cfg) }
	if commit(e) then return e end
	return nil
end

---------------------------------------------------------------------- lifecycle

local helloSoon

local function scheduleHello(delay)
	ns.cancel(helloSoon)
	helloSoon = ns.after(delay, function()
		helloSoon = nil
		Sync.hello()
	end)
end

ns.on("PLUSONE_GUILD_READY", function(guildName)
	tag = ns.base36(ns.hash(guildName))
	Ledger.attach(guildName)
	scheduleHello(8 + math.random() * 4)
end)

ns.on("PLUSONE_GUILD_LEFT", function()
	tag = nil
	Ledger.detach()
end)

ns.on("PLUSONE_ROSTER", function()
	if pendingCount > 0 and retryPending() > 0 then ns.fire("PLUSONE_LEDGER_CHANGED") end
end)

ns.on("PLAYER_LOGIN", function()
	ns.every(60, function()
		if tag and nextHelloAt and GetTime() >= nextHelloAt then Sync.hello() end
	end)
end)

function Sync.now()
	if not tag then ns.print("You need to be in a guild for this.") return end
	exchanged = {}
	Sync.hello()
	ns.print("Comparing with the guild. Anything missing gets swapped in the background.")
end
