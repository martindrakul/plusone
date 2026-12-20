-- Gargul: log MS/OS +1s for the awards you make, keep them right when you edit or
-- delete an award, open the roll window when Gargul starts a roll, and keep Gargul's
-- own +1 numbers and PlusOne in sync both ways.
--
-- Only the officer who hands out the item logs it (Gargul tells everyone in the raid
-- about awards, so every client would otherwise try).

local _, ns = ...

local Gargul = {}
ns.GargulBridge = Gargul

local DISENCHANT = "||de||"           -- Gargul's winner for items sent to the disenchanter
local DISENCHANT_EXPORT = "_disenchanted"
local hooked = false
local warnedNotEditor = false

local function GL()
	local gl = _G.Gargul
	if type(gl) == "table" and type(gl.Events) == "table" and type(gl.Events.register) == "function" then
		return gl
	end
	return nil
end

function Gargul.available()
	return GL() ~= nil
end

-- Gargul's imported TMB data ({ Items = { [itemID] = { { character, prio, type } } }, MetaData }).
function Gargul.tmb()
	local gl = GL()
	local db = gl and gl.DB
	return type(db) == "table" and type(db.TMB) == "table" and db.TMB or nil
end

local function isMe(name)
	return ns.key(name) ~= nil and ns.key(name) == ns.myKey()
end

local function itemIDOf(award)
	return tonumber(award.itemID) or ns.Rolls.itemIDFromLink(award.itemLink)
end

local function quality(itemID, link)
	local q
	if C_Item and C_Item.GetItemQualityByID then q = C_Item.GetItemQualityByID(itemID) end
	if not q and type(link) == "string" then
		q = tonumber(link:match("|cnIQ(%d):")) -- Forever links carry the quality
	end
	return q
end

-- Did this go to the disenchanter rather than to someone who won it? Gargul's Disenchant
-- button records the winner as "||de||". Handing the item to the player set as
-- disenchanter, when they didn't roll on it, counts as disenchanting too.
function Gargul.isDisenchant(award)
	local winner = award.awardedTo
	if winner == DISENCHANT or winner == DISENCHANT_EXPORT then return true end
	local gl = GL()
	local de = gl and gl.PackMule and gl.PackMule.disenchanter
	if type(de) ~= "string" or ns.key(de) ~= ns.key(winner) then return false end
	for _, roll in ipairs(type(award.Rolls) == "table" and award.Rolls or {}) do
		if type(roll) == "table" and ns.key(roll.player) == ns.key(winner) then return false end
	end
	return true
end

-- Should this award count as a +1, and which kind?
function Gargul.kindFor(award)
	if type(award) ~= "table" or not award.checksum then return nil end
	if award.isBonusLoot then return nil end
	local winner = award.awardedTo
	if type(winner) ~= "string" or winner == "" then return nil end
	if Gargul.isDisenchant(award) then return nil end
	if not ns.Guild.has(ns.key(winner)) then
		ns.debug("%s isn't in the guild, no +1", winner)
		return nil
	end
	local itemID = itemIDOf(award)
	local q = itemID and quality(itemID, award.itemLink)
	if q and q < ns.Ledger.config().quality then return nil end
	return award.OS and "O" or "M"
end

local function canLog()
	if not ns.Ledger.ready() then return false end
	if ns.iAmEditor() then return true end
	if not warnedNotEditor then
		warnedNotEditor = true
		ns.print("Gargul awards you hand out aren't logged as +1s, because you aren't an officer in PlusOne. Ask an officer to add you to the trusted list.")
	end
	return false
end

local function gid(award)
	return "g" .. (tostring(award.checksum):gsub("[^%w]", ""))
end

-- Log an award we haven't logged yet: the item, with a +1 (delta 1) or without (0).
-- dedupeSeconds: skip it when the winner already got the same item that recently
-- (say from the roll window).
local function logNew(award, kind, id, dedupeSeconds, delta, note)
	local itemID = itemIDOf(award)
	local winnerKey = ns.key(award.awardedTo)
	if itemID and ns.Ledger.recentAward(winnerKey, itemID, dedupeSeconds) then
		ns.debug("%s already has this item logged, skipped", award.awardedTo)
		return
	end
	ns.Actions.adjust(award.awardedTo, kind, delta, { id = id, itemID = itemID, gargul = gid(award), note = note })
end

-- Every item handed to a guild member is logged. It comes with a +1 only when
-- Gargul's +1 tickbox was ticked (an OS +1 with its offspec box ticked too) and the
-- raid counts +1s. Nothing ticked: logged without a +1, like a quest item or recipe.
-- ticked: Gargul's +1 tickbox was ticked for this award. That logs it even with
-- "Log the Gargul awards I hand out" turned off.
function Gargul.onAwarded(award, ticked)
	if type(award) ~= "table" or not isMe(award.awardedBy) then return end
	if not ns.db.settings.autoGargul and not ticked then return end
	local kind = Gargul.kindFor(award)
	if not kind or not canLog() then return end
	local id = gid(award)
	if ns.Ledger.has(id) then return end
	local counting = ns.Raid.counting()
	if ticked and not counting then ns.debug("this raid doesn't count +1s: %s's item logged without one", tostring(award.awardedTo)) end
	logNew(award, kind, id, 600, (ticked and counting) and 1 or 0)
end

-- Gargul also reports edits for small things (like the item being traded), so only
-- act when the winner or MS/OS actually changed.
function Gargul.onEdited(award)
	if type(award) ~= "table" or not award.checksum or not isMe(award.awardedBy) then return end
	if not ns.Ledger.ready() then return end
	local g = gid(award)
	local live, any = ns.Ledger.fromGargul(g)
	if #live == 0 and not ns.db.settings.autoGargul then return end
	if not canLog() then return end
	local kind = Gargul.kindFor(award)
	if #live == 0 then
		-- Never logged (skipped, or awarded before PlusOne): log it now.
		-- Logged and then undone by an officer: leave it alone.
		if not any and kind then logNew(award, kind, g, 86400, 0) end
		return
	end
	local winnerKey = kind and ns.key(award.awardedTo)
	if #live == 1 and kind and ns.key(live[1].p) == winnerKey and live[1].k == kind then return end
	-- Keep whatever it was: with a +1 or without.
	local delta = 0
	for _, e in ipairs(live) do if e.d > 0 then delta = 1 end end
	for _, e in ipairs(live) do ns.Actions.undo(e.id, "Gargul award changed") end
	if kind then
		ns.Actions.adjust(award.awardedTo, kind, delta, {
			id = g .. ns.base36(ns.now()) .. ns.randomId(2), itemID = itemIDOf(award), gargul = g,
			note = "Gargul award changed",
		})
	end
end

function Gargul.onUnawarded(award)
	if type(award) ~= "table" or not award.checksum or not isMe(award.awardedBy) then return end
	if not ns.Ledger.ready() then return end
	local live = ns.Ledger.fromGargul(gid(award))
	if #live == 0 or not canLog() then return end
	for _, e in ipairs(live) do
		ns.Actions.undo(e.id, "Gargul award deleted")
	end
end

---------------------------------------------------------------------- Gargul's +1 column
--
-- Gargul keeps one +1 number per player and can sort its roll table by it (fewest
-- first, within MS and within OS). PlusOne fills that number in on this client only:
--   * someone who rolled in the current Gargul roll-off gets the count for the kind
--     they rolled (MS +1s for an MS roll, OS +1s for an OS roll), or 0 in a raid
--     that doesn't count +1s, so Gargul ranks the rolls the same way PlusOne does
--   * everyone else gets their MS +1s
-- Nothing is broadcast through Gargul; every member's PlusOne fills in their own.
--
-- And the other way: when an officer changes a +1 in Gargul, PlusOne logs it.
--   * the arrows in Gargul's +1 window are logged as a +1 change for that player:
--     MS, or OS for someone who rolled OS in the current roll-off, because that's
--     the number Gargul was showing for them
--   * Gargul's +1 tickbox when awarding goes with the award, which PlusOne logs
--     anyway, so it isn't counted twice
--   * anything else that rewrites Gargul's numbers (its Clear button, an import,
--     data another player shares) gets PlusOne's numbers put back
-- Only officers can change +1s; for anyone else Gargul's number is put back.

local rollKinds = {}   -- key -> "M" or "O" for players in the current Gargul roll-off
local rollNames = {}   -- key -> name as Gargul has it
local exportTimer

local PAIR_SECONDS = 2   -- how long a Gargul +1 waits to see if it came with an award
local pending = {}       -- key -> { name, delta, kind, at } for +1 changes made in Gargul
local flushTimer
local writing = false    -- PlusOne itself is writing Gargul's numbers
local queueing = 0       -- inside Gargul's queueUpdate (its arrows and +1 tickbox)
local outsideChange = false
local lastPutBackNote
local watching = false

local function plusOnesApi()
	local gl = GL()
	local p = gl and gl.PlusOnes
	if type(p) == "table" and type(p.setPlusOnes) == "function" and type(p.getPlusOnes) == "function" then
		return p
	end
	return nil
end

function Gargul.valueFor(key)
	local ms, os = ns.Ledger.counts(key)
	local kind = rollKinds[key]
	if kind then
		if not ns.Raid.counting() then return 0 end
		return math.max(0, kind == "O" and os or ms)
	end
	return math.max(0, ms)
end

function Gargul.exportPlusOnes()
	if not ns.db or not ns.db.settings.gargulPlusOnes or not ns.Ledger.ready() then return 0 end
	local api = plusOnesApi()
	if not api then return 0 end
	local names = {}
	for key, row in pairs(ns.Ledger.standings()) do names[key] = row.name end
	for key, name in pairs(rollNames) do names[key] = names[key] or name end
	if type(api.all) == "function" then
		for name in pairs(api:all() or {}) do
			local key = ns.key(name)
			if key and not names[key] then names[key] = name end
		end
	end
	-- Players outside the guild are none of PlusOne's business: leave their numbers alone.
	for key in pairs(names) do
		if not ns.Guild.has(key) then names[key] = nil end
	end
	writing = true
	local ok, changed = pcall(function()
		local n = 0
		for key, name in pairs(names) do
			-- A change just made in Gargul is still waiting to be logged; leave it be.
			if not pending[key] then
				local want = Gargul.valueFor(key)
				local have = tonumber(api:getPlusOnes(name)) or 0
				if want ~= have then
					if want > 0 or type(api.deletePlusOnes) ~= "function" then
						api:setPlusOnes(name, want, true)
					else
						api:deletePlusOnes(name, true)
					end
					n = n + 1
				end
			end
		end
		return n
	end)
	writing = false
	if not ok then
		ns.debug("couldn't update Gargul's +1s: %s", tostring(changed))
		return 0
	end
	return changed
end

local function exportSoon()
	if exportTimer then return end
	exportTimer = ns.after(1, function()
		exportTimer = nil
		queueing = 0   -- only means something while Gargul's queueUpdate is running
		local ok, changed = pcall(Gargul.exportPlusOnes)
		if outsideChange then
			outsideChange = false
			local now = GetTime()
			if ok and changed > 0 and (not lastPutBackNote or now - lastPutBackNote > 60) then
				lastPutBackNote = now
				ns.print("Gargul's +1s were changed outside PlusOne (its Clear button, an import, or data someone shared), so PlusOne put its numbers back. To change a +1, use the arrows in Gargul's +1 window or PlusOne itself.")
			end
		end
	end)
end

-- Gargul keeps names lowercase in places ("nax waterboy"); log them the way the guild has them.
local function properName(key, name)
	local member = ns.Guild.members[key]
	if member and member.name then return member.name end
	local row = ns.Ledger.standings()[key]
	if row and row.name then return row.name end
	if rollNames[key] then return ns.displayName(rollNames[key]) end
	return ns.normalizeTyped(name) or name
end

local function applyGargulChange(key, p)
	if not ns.db.settings.gargulPlusOnes or not ns.Ledger.ready() then return end
	local name = properName(key, p.name)
	if not ns.iAmEditor() then
		ns.print(("Only officers can change +1s, so %s's +1 in Gargul was put back."):format(name))
		return
	end
	local ms, os = ns.Ledger.counts(key)
	local have = math.max(0, p.kind == "O" and os or ms)
	local delta = math.max(-have, math.max(-100, math.min(100, p.delta)))
	if delta == 0 then return end
	ns.Actions.adjust(name, p.kind, delta, { note = "changed in Gargul" })
end

local function flushPending()
	flushTimer = nil
	local now, waiting = GetTime(), false
	for key, p in pairs(pending) do
		if now - p.at >= PAIR_SECONDS then
			pending[key] = nil
			if p.delta ~= 0 then applyGargulChange(key, p) end
		else
			waiting = true
		end
	end
	if waiting then flushTimer = ns.after(PAIR_SECONDS, flushPending) end
	exportSoon()   -- put Gargul back for anything that wasn't logged
end

-- A +1 changed in Gargul by the officer on this client. Wait a moment before logging
-- it: if an award to the same player follows, it was Gargul's +1 tickbox instead.
-- Noted even with "Keep Gargul's +1s in sync" off, because the tickbox decides
-- whether an award counts as a +1; only the sync itself needs that setting.
local function noteGargulChange(name, delta)
	if delta == 0 or not ns.db then return end
	local key = ns.key(name)
	if not key or not ns.Guild.has(key) then return end
	local p = pending[key]
	if not p then
		p = { name = name, delta = 0 }
		pending[key] = p
	end
	p.delta = p.delta + delta
	p.kind = rollKinds[key] or "M"
	p.at = GetTime()
	if not flushTimer then flushTimer = ns.after(PAIR_SECONDS, flushPending) end
end

-- Was Gargul's +1 tickbox ticked for this award? Then that +1 belongs to the award.
local function takeTickbox(award)
	if type(award) ~= "table" or not isMe(award.awardedBy) then return false end
	local key = ns.key(award.awardedTo)
	local p = key and pending[key]
	if not p or p.delta <= 0 or GetTime() - p.at > PAIR_SECONDS then return false end
	p.delta = p.delta - 1
	if p.delta == 0 then pending[key] = nil end
	ns.debug("Gargul's +1 for %s goes with the award", tostring(award.awardedTo))
	return true
end

local function readGargul(api, name)
	if type(name) ~= "string" then return nil end
	local ok, v = pcall(api.getPlusOnes, api, name)
	return ok and tonumber(v) or 0
end

-- Gargul's arrows, its +1 tickbox and roll brackets that add a +1 all go through
-- PlusOnes:queueUpdate, so watch that one. Its imports and shared data don't.
local function watchGargulEdits(api)
	if watching or type(api.queueUpdate) ~= "function" then return end
	watching = true
	local original = api.queueUpdate
	local function finish(self, name, before, ...)
		queueing = math.max(0, queueing - 1)
		if before then noteGargulChange(name, (readGargul(self, name) or 0) - before) end
		return ...
	end
	api.queueUpdate = function(self, name, ...)
		local before = readGargul(self, name)
		queueing = queueing + 1
		return finish(self, name, before, original(self, name, ...))
	end
end

local function onGargulChanged()
	if writing or not ns.db or not ns.db.settings.gargulPlusOnes then return end
	if queueing == 0 then outsideChange = true end
	exportSoon()
end

-- Note which kind each roller rolled, then update Gargul's numbers before it redraws.
local function onRollAccepted()
	local gl = GL()
	local r = gl and gl.RollOff and gl.RollOff.CurrentRollOff
	if not r or type(r.Rolls) ~= "table" then return end
	for _, roll in ipairs(r.Rolls) do
		local key = type(roll) == "table" and ns.key(roll.player)
		if key and not rollKinds[key] and ns.Guild.has(key) then
			local kind = ns.Rolls.classify(tonumber(roll.min), tonumber(roll.max))
			if kind then
				rollKinds[key] = kind
				rollNames[key] = roll.player
			end
		end
	end
	pcall(Gargul.exportPlusOnes)
end

local function onRollStarted()
	rollKinds, rollNames = {}, {}
	pcall(Gargul.exportPlusOnes)
end

function Gargul.hook()
	if hooked then return true end
	local gl = GL()
	if not gl then return false end
	local ok = pcall(function()
		gl.Events:register("PlusOneAwarded", "GL.ITEM_AWARDED", function(_, award)
			Gargul.onAwarded(award, takeTickbox(award))
		end)
		gl.Events:register("PlusOneAwardEdited", "GL.ITEM_AWARD_EDITED", function(_, award) Gargul.onEdited(award) end)
		gl.Events:register("PlusOneUnawarded", "GL.ITEM_UNAWARDED", function(_, award) Gargul.onUnawarded(award) end)
		gl.Events:register("PlusOneRollStarted", "GL.ROLLOFF_STARTED", function()
			onRollStarted()
			local r = gl.RollOff and gl.RollOff.CurrentRollOff
			if r and r.itemLink then ns.Rolls.start(r.itemLink, "gargul") end
		end)
		gl.Events:register("PlusOneRollAccepted", "GL.ROLLOFF_ROLL_ACCEPTED", function() onRollAccepted() end)
		gl.Events:register("PlusOneRollStopped", "GL.ROLLOFF_STOPPED", function() ns.Rolls.stop() end)
		gl.Events:register("PlusOneGargulChanged", "GL.PLUSONES_CHANGED", function() onGargulChanged() end)
		-- Importing TMB in Gargul shares its wishlists with the guild (officers only).
		gl.Events:register("PlusOneTMBImported", "GL.TMB_IMPORTED", function()
			ns.after(1, function() ns.Wishlist.updateFromGargul(true) end)
		end)
		if type(gl.PlusOnes) == "table" then watchGargulEdits(gl.PlusOnes) end
	end)
	hooked = ok
	if ok then ns.debug("hooked into Gargul") end
	return ok
end

ns.on("PLAYER_LOGIN", function() Gargul.hook() end)
ns.on("PLAYER_ENTERING_WORLD", function()
	Gargul.hook()
	ns.after(5, exportSoon)
end)
ns.on("PLUSONE_LEDGER_CHANGED", exportSoon)
ns.on("PLUSONE_RAID_MODE", exportSoon)
ns.on("GROUP_LEFT", function()
	rollKinds, rollNames = {}, {}
	exportSoon()
end)
