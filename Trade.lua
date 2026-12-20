-- Trade helper. Items the loot master ended up with (not handed out in time, or kept
-- on purpose) go to their winner by trade: when the winner opens a trade with the
-- loot master, PlusOne puts their items in. Bound items can still be traded for two
-- hours to anyone who could have looted them.

local _, ns = ...

local Trade = {}
ns.Trade = Trade

local MAX_AGE = 3 * 3600      -- after this the game won't let it be traded anyway
local MAX_SLOTS = 6
local partner                 -- key of who we're trading with
local inWindow = {}           -- links on our side of the trade window right now
local toAdd = {}              -- { bag, slot } still to put in
local addTimer

local function list()
	if not ns.db then return {} end
	if type(ns.db.trades) ~= "table" then ns.db.trades = {} end
	return ns.db.trades
end

-- Items waiting to be traded: { link, itemID, to, name, at }
function Trade.pending()
	return list()
end

function Trade.queue(link, toKey, toName)
	local itemID = ns.Rolls.itemIDFromLink(link)
	if not itemID or not toKey then return false end
	table.insert(list(), { link = link, itemID = itemID, to = toKey, name = toName or toKey, at = ns.now() })
	ns.print(("%s goes to %s by trade. When they open a trade with you, PlusOne puts it in."):format(link, toName or toKey))
	ns.fire("PLUSONE_TRADES")
	return true
end

function Trade.remove(entry)
	local l = list()
	for i, e in ipairs(l) do
		if e == entry then
			table.remove(l, i)
			ns.fire("PLUSONE_TRADES")
			return true
		end
	end
	return false
end

function Trade.forPlayer(key)
	local out = {}
	for _, e in ipairs(list()) do
		if e.to == key then out[#out + 1] = e end
	end
	return out
end

-- Ask the winner over: open a trade with them (needs them close by).
function Trade.open(entry)
	local unit = ns.Session.unitOf(entry.to)
	if not unit then ns.print(("%s isn't in the group."):format(entry.name)) return false end
	if CheckInteractDistance and not CheckInteractDistance(unit, 2) then
		ns.print(("%s is too far away to trade."):format(entry.name))
		return false
	end
	if InitiateTrade then InitiateTrade(unit) end
	return true
end

---------------------------------------------------------------------- the bags

local tradeTimePrefix
local function canStillTrade(bag, slot)
	if not tradeTimePrefix then
		local s = BIND_TRADE_TIME_REMAINING or "You may trade this item with players that were also eligible to loot this item for the next %s."
		tradeTimePrefix = (s:match("^(.-)%%") or s):lower()
	end
	local info = C_Container and C_Container.GetContainerItemInfo and C_Container.GetContainerItemInfo(bag, slot)
	if not info then return false end
	if not info.isBound then return true end
	-- Bound from group loot: the tooltip says how long it can still be traded.
	if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return true end
	local data = C_TooltipInfo.GetBagItem(bag, slot)
	for _, line in ipairs(data and data.lines or {}) do
		local text = line.leftText
		if type(text) == "string" and ns.readable(text) and text:lower():find(tradeTimePrefix, 1, true) then return true end
	end
	return false
end

-- "3 hours 59 min" -> seconds.
local function duration(text)
	local total, any = 0, false
	for n, unit in text:gmatch("(%d+)%s*(%a+)") do
		local u = unit:lower():sub(1, 1)
		local mult = (u == "d" and 86400) or (u == "h" and 3600) or (u == "m" and 60) or (u == "s" and 1) or nil
		if mult then total, any = total + tonumber(n) * mult, true end
	end
	return any and total or nil
end

-- How long an item in our bags can still be traded, in seconds: the soonest of our
-- copies. nil when we can't tell, or it isn't bound (no limit).
function Trade.timeLeft(itemID)
	if not itemID or not (C_Container and C_Container.GetContainerNumSlots) then return nil end
	if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil end
	canStillTrade(0, 0)   -- (sets up the prefix)
	local best
	for bag = 0, 4 do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			if C_Container.GetContainerItemID(bag, slot) == itemID then
				local data = C_TooltipInfo.GetBagItem(bag, slot)
				for _, line in ipairs(data and data.lines or {}) do
					local text = line.leftText
					if type(text) == "string" and ns.readable(text) and tradeTimePrefix then
						local at = text:lower():find(tradeTimePrefix, 1, true)
						local secs = at and duration(text:sub(at + #tradeTimePrefix))
						if secs and (not best or secs < best) then best = secs end
					end
				end
			end
		end
	end
	return best
end

local function findInBags(itemID, used)
	if not (C_Container and C_Container.GetContainerNumSlots) then return nil end
	for bag = 0, 4 do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local pos = bag .. ":" .. slot
			if not used[pos] and C_Container.GetContainerItemID(bag, slot) == itemID and canStillTrade(bag, slot) then
				return bag, slot
			end
		end
	end
	return nil
end
Trade.findInBags = findInBags

---------------------------------------------------------------------- the trade window

local function tradeShown()
	return TradeFrame and TradeFrame:IsShown()
end

local function addNext()
	addTimer = nil
	if not tradeShown() then toAdd = {} return end
	local pos = table.remove(toAdd, 1)
	if not pos then return end
	if C_Container and C_Container.UseContainerItem then C_Container.UseContainerItem(pos.bag, pos.slot) end
	if #toAdd > 0 then addTimer = ns.after(0.3, addNext) end
end

local function snapshot()
	inWindow = {}
	if not GetTradePlayerItemLink then return end
	for i = 1, MAX_SLOTS do
		local link = GetTradePlayerItemLink(i)
		if link then inWindow[#inWindow + 1] = link end
	end
end

local function onShow()
	partner, inWindow, toAdd = nil, {}, {}
	local name = UnitName and UnitName("NPC")
	if not ns.readable(name) then return end
	partner = ns.key(ns.unitName("NPC") or name)
	local mine = Trade.forPlayer(partner)
	if #mine == 0 then return end
	local used, missing = {}, {}
	for _, e in ipairs(mine) do
		if #toAdd >= MAX_SLOTS then break end
		local bag, slot = findInBags(e.itemID, used)
		if bag then
			used[bag .. ":" .. slot] = true
			toAdd[#toAdd + 1] = { bag = bag, slot = slot }
		else
			missing[#missing + 1] = e.link
		end
	end
	if #missing > 0 then
		ns.print(("Couldn't find %s in your bags (or it can't be traded any more)."):format(table.concat(missing, ", ")))
	end
	if #toAdd > 0 then addTimer = ns.after(0.2, addNext) end
end

-- The trade went through: whatever of theirs we gave them is done.
local function onComplete()
	if not partner then return end
	local gave = {}
	for _, link in ipairs(inWindow) do
		local id = ns.Rolls.itemIDFromLink(link)
		if id then gave[id] = (gave[id] or 0) + 1 end
	end
	local done = {}
	for _, e in ipairs(Trade.forPlayer(partner)) do
		if (gave[e.itemID] or 0) > 0 then
			gave[e.itemID] = gave[e.itemID] - 1
			done[#done + 1] = e
		end
	end
	for _, e in ipairs(done) do
		Trade.remove(e)
		ns.print(("Traded %s to %s."):format(e.link, e.name))
	end
	partner, inWindow = nil, {}
end

ns.on("TRADE_SHOW", onShow)
ns.on("TRADE_PLAYER_ITEM_CHANGED", snapshot)
ns.on("TRADE_ACCEPT_UPDATE", snapshot)
ns.on("UI_INFO_MESSAGE", function(_, msg)
	if msg == (ERR_TRADE_COMPLETE or "Trade complete.") then onComplete() end
end)
ns.on("TRADE_CLOSED", function()
	if addTimer then ns.cancel(addTimer) addTimer = nil end
	toAdd = {}
end)

-- Forget trades the game won't allow any more.
ns.on("PLAYER_ENTERING_WORLD", function()
	if not ns.db then return end
	local l, kept = list(), {}
	for _, e in ipairs(l) do
		if ns.now() - (e.at or 0) <= MAX_AGE then
			kept[#kept + 1] = e
		else
			ns.print(("Dropped %s for %s from the trade list: it's too long ago to trade."):format(e.link or "an item", e.name or "?"))
		end
	end
	ns.db.trades = kept
end)
