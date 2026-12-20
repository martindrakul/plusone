-- The master looter's window for a loot session, in one place like Gargul's: start
-- or end the session and pick the disenchanter at the top; the items of the corpses
-- they open on the left; the picked item on the right, with its rolls ranked by
-- wishlist and +1s, Start roll / Stop roll, Reroll tie, the +1 for the winner, Award
-- and Disenchant. After an item is handed out it moves on to the next one.
-- Opens by itself when a corpse has new items. /po session.

local _, ns = ...

local LootWindow = {}
ns.LootWindow = LootWindow

local UI = ns.UI
local frame
local pendingDE      -- the disenchanter picked before the session starts
local selectedKey    -- the item shown on the right

local LEFT_W = 300

local COLS = {
	{ key = "item", text = "Item", width = 176 },
	{ key = "status", text = "Status", width = 0 },
}

local GREY, ORANGE, GREEN, PURPLE, RED = "|cff999999", "|cffff8800", "|cff7fd17f", "|cffb08fff", "|cffff4040"

local function savePosition()
	local point, _, relPoint, x, y = frame:GetPoint(1)
	ns.db.ui.loot = { point = point, relPoint = relPoint, x = x, y = y }
end

local function secondsLeft(t)
	return math.max(0, math.ceil((t or 0) - GetTime()))
end

local function rolling(e)
	return e.rolls ~= nil and e.rolls.open
end

-- How long an item in our bags can still be traded (seconds, or nil if we can't tell).
-- Read from the item's tooltip, so not more often than every few seconds.
local tradeLeftCache = {}
local function tradeLeft(e)
	if e.state ~= "kept" or not e.itemID then return nil end
	local c = tradeLeftCache[e.itemID]
	if not c or GetTime() - c.at > 5 then
		c = { at = GetTime(), left = ns.Trade.timeLeft(e.itemID) }
		tradeLeftCache[e.itemID] = c
		c.until_ = c.left and (GetTime() + c.left)
	end
	return c.until_ and math.max(0, c.until_ - GetTime()) or nil
end

local function timeText(secs)
	secs = math.floor(secs)
	if secs >= 3600 then return ("%dh %02dm"):format(math.floor(secs / 3600), math.floor(secs % 3600 / 60)) end
	return ("%dm"):format(math.max(1, math.floor(secs / 60)))
end

-- "in your bags, 3h 12m left to trade"
local function bagsText(e, short)
	local left = tradeLeft(e)
	if short then return "Bags" .. (left and (" · " .. timeText(left)) or "") end
	return "in your bags" .. (left and (", " .. timeText(left) .. " left to trade") or "")
end

local function firstRoll(e)
	local r = ns.Session.ranked(e)[1]
	return r and r.kind and r or nil
end

-- What's happening with an item, in full (the panel) or short (the list).
local function statusText(e, short)
	local d = e.decision
	if e.state == "given" then
		local plus = e.plusOne and e.kind and (" (" .. ns.kindLabel(e.kind) .. ")") or ""
		return GREEN .. "To " .. UI.nameOf(e.given) .. plus .. "|r"
	elseif e.state == "disenchanted" then
		return PURPLE .. (short and "DE: " or "Disenchanted by ") .. UI.nameOf(e.given) .. "|r"
	elseif e.state == "gone" then
		local to = e.given and (" to " .. UI.nameOf(e.given)) or ""
		return GREY .. (short and "Not by PlusOne" or ("Handed out without PlusOne" .. to)) .. "|r"
	elseif e.state == "giving" then
		return "Handing out..."
	elseif e.state == "waiting" and d and d.sent then
		return ORANGE .. (short and ("Did " .. UI.nameOf(d.to) .. " get it?")
			or ("Did " .. UI.nameOf(d.to) .. " get it? Loot the corpse or right-click it on the left")) .. "|r"
	elseif e.state == "waiting" and d then
		return ORANGE .. "To " .. UI.nameOf(d.to) .. (short and ": loot corpse" or ": loot the corpse to hand it out") .. "|r"
	elseif rolling(e) then
		local what = e.rolls.reroll and "Reroll" or "Rolling"
		return ("%s%s, %ds|r"):format(GREEN, what, secondsLeft(e.rollEndsAt))
	elseif e.rolls then
		local list = ns.Session.ranked(e)
		local text
		if ns.Rolls.tiedForFirst(list) then
			text = RED .. "Tie for first|r"
		elseif firstRoll(e) then
			text = (short and "|cffffffff%s|r first" or "Rolled: |cffffffff%s|r is first"):format(firstRoll(e).name)
		else
			text = short and "Nobody rolled" or "Rolled, nobody wants it"
		end
		if e.state == "kept" then text = text .. GREY .. " (" .. bagsText(e, short) .. ")|r" end
		return text
	elseif e.state == "kept" then
		if short then return ORANGE .. bagsText(e, true) .. "|r" end
		return ORANGE .. "Not awarded, " .. bagsText(e) .. ".|r Roll it, then Award: it goes by trade."
	elseif e.state == "rolled" then
		return short and "Roll again" or GREY .. "Its rolls were lost in a reload: roll it again.|r"
	end
	return short and "On the corpse" or "On the corpse: roll it, or Disenchant"
end

-- Items still to hand out, in order: those still on a corpse (oldest first), then
-- those in our bags by the time left to trade them (least first).
local function openItems()
	local corpse, bags = {}, {}
	for i, e in ipairs(ns.Session.items()) do
		if not e.done then
			if e.state == "kept" then
				bags[#bags + 1] = { e = e, left = tradeLeft(e), at = e.keptAt or 0, i = i }
			else
				corpse[#corpse + 1] = e
			end
		end
	end
	table.sort(bags, function(a, b)
		if a.left and b.left and a.left ~= b.left then return a.left < b.left end
		if (a.left ~= nil) ~= (b.left ~= nil) then return a.left ~= nil end
		if a.at ~= b.at then return a.at < b.at end
		return a.i < b.i
	end)
	for _, x in ipairs(bags) do corpse[#corpse + 1] = x.e end
	return corpse
end

-- What's left to hand out first, then trades, then what's done (newest first).
local function rows()
	local out = {}
	for _, e in ipairs(openItems()) do out[#out + 1] = { kind = "item", e = e } end
	for _, t in ipairs(ns.Trade.pending()) do out[#out + 1] = { kind = "trade", t = t } end
	local list = ns.Session.items()
	for i = #list, 1, -1 do
		if list[i].done then out[#out + 1] = { kind = "item", e = list[i] } end
	end
	return out
end
LootWindow.rows = rows

-- The item on the right: the one picked, else the next one to hand out. Once the picked
-- one is handed out, it moves on to the next (unless it was picked after it was done).
local function nextOpen(after)
	local list = openItems()
	if after and not after.done then
		-- Still open (it stays listed): the one after it, else from the top.
		for i, e in ipairs(list) do
			if e == after then return list[i + 1] or (list[1] ~= after and list[1]) or nil end
		end
	end
	for _, e in ipairs(list) do
		if e ~= after then return e end
	end
	return nil
end

local function selectedEntry()
	local e = selectedKey and ns.Session.entry(selectedKey)
	if e and e.done and not e.viewed then
		local n = nextOpen(e)
		if n then e = n end
	end
	if not e then
		local list = ns.Session.items()
		e = nextOpen() or list[#list]
	end
	selectedKey = e and e.key
	return e
end
LootWindow.selected = selectedEntry

function LootWindow.select(e)
	if not e then return end
	selectedKey = e.key
	e.viewed = e.done or nil
	LootWindow.show()
end

-- Group members by name, for the disenchanter and "Give to".
local function groupMembers()
	local out = {}
	for key in pairs(ns.Guild.groupKeys()) do out[#out + 1] = { key = key, name = UI.nameOf(key) } end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

local function setDE(key)
	if ns.Session.active() then ns.Session.setDisenchanter(key) else pendingDE = key end
	if key then ns.db.settings.lastDE = key end
	LootWindow.refresh()
end

-- "Who disenchants?" then(key) once picked; key is nil for "Nobody for now".
local function chooseDE(owner, andThen)
	local entries = { { title = true, text = "Who disenchants?" } }
	for _, m in ipairs(groupMembers()) do
		local who = m
		entries[#entries + 1] = { text = who.name, fn = function()
			setDE(who.key)
			if andThen then andThen(who.key) end
		end }
	end
	entries[#entries + 1] = { text = "Nobody for now", fn = function() if andThen then andThen(nil) end end }
	UI.menu(owner, entries)
end
LootWindow.chooseDE = chooseDE

-- Start a session (asking who disenchants if nobody is picked), or end the running one.
-- owner: what the "Who disenchants?" menu opens from.
function LootWindow.startOrStop(owner)
	if ns.Session.active() then
		ns.Session.stop()
		return
	end
	local de = pendingDE or ns.Session.rememberedDE()
	if de or not ns.inGroup() then
		ns.Session.start(de)
	else
		chooseDE(owner, function(key) ns.Session.start(key) end)
	end
end

local function give(e, key, kind, plusOne)
	ns.Session.give(e, key, kind, plusOne, "pick")
end

local function disenchant(e, owner)
	local de = ns.Session.disenchanter()
	if de then
		ns.Session.give(e, de, nil, false, "de")
	else
		chooseDE(owner, function(key) if key then ns.Session.give(e, key, nil, false, "de") end end)
	end
end

local function itemMenu(owner, e)
	local entries = { { title = true, text = e.link and e.link:match("|h%[(.-)%]|h") or "Item" } }
	if ns.Session.unsure(e) then
		local who = UI.nameOf(e.decision.to)
		entries[#entries + 1] = { text = who .. " got it: log it", fn = function() ns.Session.confirm(e, true) end }
		entries[#entries + 1] = { text = "It's still on the corpse", fn = function() ns.Session.confirm(e, false) end }
	elseif not e.done and e.state ~= "giving" then
		if rolling(e) then
			entries[#entries + 1] = { text = "Stop the roll", fn = function() ns.Session.stopRoll(e) end }
		else
			entries[#entries + 1] = { text = e.rolls and "Roll it again" or "Roll it", fn = function() ns.Session.roll(e) end }
			local giveTo = {}
			local counting = ns.Raid.counting()
			for _, m in ipairs(groupMembers()) do
				local who = m
				local sub = {}
				if counting then
					sub[#sub + 1] = { text = "With an MS +1", fn = function() give(e, who.key, "M", true) end }
					sub[#sub + 1] = { text = "With an OS +1", fn = function() give(e, who.key, "O", true) end }
				end
				sub[#sub + 1] = { text = "Without a +1", fn = function() give(e, who.key, "M", false) end }
				giveTo[#giveTo + 1] = { text = who.name, sub = sub }
			end
			entries[#entries + 1] = { text = "Give to", sub = giveTo }
			local de = ns.Session.disenchanter()
			entries[#entries + 1] = {
				text = de and ("Disenchant (" .. UI.nameOf(de) .. ")") or "Disenchant (pick who)",
				fn = function() disenchant(e, owner) end,
			}
			if e.state ~= "kept" then
				entries[#entries + 1] = { text = "Take it myself (trade it later)", fn = function() ns.Session.keep(e) end }
			end
		end
	end
	UI.menu(owner, entries)
end

local function tradeMenu(owner, t)
	UI.menu(owner, {
		{ title = true, text = (t.link and t.link:match("|h%[(.-)%]|h") or "Item") .. " to " .. t.name },
		{ text = "Open a trade with " .. t.name, fn = function() ns.Trade.open(t) end },
		{ text = "Take it off the trade list", fn = function() ns.Trade.remove(t) end },
	})
end

---------------------------------------------------------------------- the panel on the right

-- The roll picked in the panel (or the first one).
local function pickedRoll(e, list)
	list = list or ns.Session.ranked(e)
	if e and e.pick then
		for _, r in ipairs(list) do if r.key == e.pick then return r end end
	end
	return list[1]
end

local function canHandOut(e)
	return e ~= nil and not e.done and e.state ~= "giving" and not rolling(e) and not ns.Session.unsure(e)
		and not (e.state == "waiting" and e.decision and e.decision.sent)
end

-- Award: the picked roll (or the first) gets it, with the +1 that's ticked, or none.
local function award()
	local e = selectedEntry()
	if not canHandOut(e) then return end
	local r = pickedRoll(e)
	if not r then return end
	ns.Session.give(e, r.key, e.plus or r.kind or "M", e.plus ~= nil and ns.Raid.counting(), "award")
	LootWindow.refresh()
end

local function setPlus(kind)
	local e = selectedEntry()
	if not e then return end
	e.plus = kind
	LootWindow.refresh()
end

local function answersTooltip(tt)
	local e = selectedEntry()
	if not e or not e.rolls then return end
	local rolled, passed, waiting = ns.Rolls.answers(e.rolls, ns.myKey())
	tt:AddLine(e.rolls.reroll and "Tie reroll" or "Who has answered")
	tt:AddLine("Rolled: " .. (#rolled > 0 and table.concat(rolled, ", ") or "nobody"), 0.5, 0.82, 0.5, true)
	tt:AddLine("Passed: " .. (#passed > 0 and table.concat(passed, ", ") or "nobody"), 0.7, 0.7, 0.7, true)
	tt:AddLine("Waiting on: " .. (#waiting > 0 and table.concat(waiting, ", ") or "nobody"), 1, 0.53, 0, true)
	tt:AddLine("Passes come from raiders' PlusOne roll buttons. Someone without PlusOne shows as waiting until they /roll.", 0.6, 0.6, 0.6, true)
end

local function buildPanel()
	local p = CreateFrame("Frame", nil, frame, "InsetFrameTemplate")
	frame.panel = p
	p:SetPoint("TOPLEFT", frame, "TOPLEFT", LEFT_W + 10, -88)
	p:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -6, 26)

	p.item = CreateFrame("Button", nil, p)
	p.item:SetSize(36, 36)
	p.item:SetPoint("TOPLEFT", 10, -10)
	p.icon = p.item:CreateTexture(nil, "ARTWORK")
	p.icon:SetAllPoints()
	p.item:SetScript("OnEnter", function(self)
		local e = selectedEntry()
		if not e or not e.itemID then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink("item:" .. e.itemID)
		GameTooltip:Show()
	end)
	p.item:SetScript("OnLeave", function() GameTooltip:Hide() end)
	p.item:SetScript("OnClick", function()
		local e = selectedEntry()
		if e and e.link and HandleModifiedItemClick then HandleModifiedItemClick(e.link) end
	end)

	p.rollBtn = UI.button(p, "Start roll", 104, function()
		local e = selectedEntry()
		if not e then return end
		if rolling(e) then ns.Session.stopRoll(e) else ns.Session.roll(e) end
	end)
	p.rollBtn:SetPoint("TOPRIGHT", -10, -8)
	UI.tooltip(p.rollBtn, function(tt)
		local e = selectedEntry()
		if e and rolling(e) then
			tt:AddLine("Stop roll")
			tt:AddLine("End the rolls now: \"Stop your rolls!\", and the raid is told who's first.", 1, 1, 1, true)
		else
			tt:AddLine("Start roll")
			tt:AddLine(("A raid warning opens rolls for %d seconds. The last seconds are counted down, then the raid is told who's first."):format(ns.db.settings.rollSeconds or 30), 1, 1, 1, true)
		end
	end)
	p.reroll = UI.button(p, "Reroll tie", 104, function()
		local e = selectedEntry()
		if e then ns.Session.rerollTie(e) end
	end)
	p.reroll:SetPoint("TOP", p.rollBtn, "BOTTOM", 0, -2)
	UI.tooltip(p.reroll, function(tt)
		tt:AddLine("Reroll tie")
		tt:AddLine("Only the players tied for first roll again. Their PlusOne opens the roll buttons for it.", 1, 1, 1, true)
	end)

	p.name = UI.label(p, "GameFontNormalLarge")
	p.name:SetPoint("TOPLEFT", p.item, "TOPRIGHT", 8, -2)
	p.name:SetPoint("RIGHT", p.rollBtn, "LEFT", -8, 0)
	p.state = UI.label(p, "GameFontHighlightSmall")
	p.state:SetPoint("TOPLEFT", p.name, "BOTTOMLEFT", 0, -4)
	p.state:SetPoint("RIGHT", p.rollBtn, "LEFT", -8, 0)

	p.timer = CreateFrame("StatusBar", nil, p)
	p.timer:SetPoint("TOPLEFT", 10, -54)
	p.timer:SetPoint("RIGHT", p.reroll, "LEFT", -8, 0)
	p.timer:SetHeight(10)
	p.timer:SetStatusBarTexture("Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar")
	p.timer:SetStatusBarColor(1, 0.82, 0)
	local timerBg = p.timer:CreateTexture(nil, "BACKGROUND")
	timerBg:SetAllPoints()
	timerBg:SetColorTexture(0, 0, 0, 0.6)

	p.answers = UI.label(p, "GameFontHighlightSmall")
	p.answers:SetPoint("TOPLEFT", 10, -68)
	p.answers:SetPoint("RIGHT", p, "RIGHT", -10, 0)
	p.answersHover = CreateFrame("Frame", nil, p)
	p.answersHover:SetAllPoints(p.answers)
	UI.tooltip(p.answersHover, answersTooltip)

	p.list = ns.RollWindow.newList(p, {
		list = function() return ns.Session.ranked(selectedEntry()) end,
		selected = function(list) return pickedRoll(selectedEntry(), list) end,
		select = function(key)
			local e = selectedEntry()
			if e then e.pick = key end
			LootWindow.refresh()
		end,
	})
	p.list.headers:SetPoint("TOPLEFT", p, "TOPLEFT", 2, -84)
	p.list.headers:SetPoint("TOPRIGHT", p, "TOPRIGHT", -22, -84)

	-- The +1 for the winner, under the rolls. Nothing ticked: no +1.
	p.plusRow = CreateFrame("Frame", nil, p)
	p.plusRow:SetPoint("BOTTOMLEFT", 8, 4)
	p.plusRow:SetPoint("RIGHT", p, "RIGHT", -8, 0)
	p.plusRow:SetHeight(26)
	local plusLabel = p.plusRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	plusLabel:SetPoint("LEFT", 0, 0)
	plusLabel:SetText("+1 for the winner:")
	local function plusNow() local e = selectedEntry() return e and e.plus end
	p.plusMS = UI.checkbox(p.plusRow, "MS +1", function() return plusNow() == "M" end,
		function(v) setPlus(v and "M" or nil) end)
	p.plusMS:SetPoint("LEFT", plusLabel, "RIGHT", 8, 0)
	p.plusOS = UI.checkbox(p.plusRow, "OS +1", function() return plusNow() == "O" end,
		function(v) setPlus(v and "O" or nil) end)
	p.plusOS:SetPoint("LEFT", p.plusMS, "RIGHT", 62, 0)
	p.plusNone = p.plusRow:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	p.plusNone:SetPoint("LEFT", p.plusOS, "RIGHT", 62, 0)
	p.plusNone:SetText("none ticked: no +1")

	-- Along the bottom, under the panel.
	frame.award = UI.button(frame, "Award", 100, award)
	frame.award:SetPoint("BOTTOMLEFT", LEFT_W + 8, 4)
	UI.tooltip(frame.award, function(tt)
		local e = selectedEntry()
		local r = e and pickedRoll(e)
		tt:AddLine("Award")
		tt:AddLine((r and (r.name .. " gets it") or "The picked roll gets it") .. " straight from the corpse.", 1, 1, 1, true)
		if e and e.plus and ns.Raid.counting() then
			tt:AddLine(("With an %s +1."):format(ns.kindLabel(e.plus)), 0.5, 0.82, 0.5, true)
		else
			tt:AddLine("Without a +1. Tick MS +1 or OS +1 for one.", 1, 0.53, 0, true)
		end
	end)
	frame.de = UI.button(frame, "Disenchant", 100, function(self)
		local e = selectedEntry()
		if canHandOut(e) then disenchant(e, self) end
	end)
	frame.de:SetPoint("LEFT", frame.award, "RIGHT", 0, 0)
	UI.tooltip(frame.de, function(tt)
		tt:AddLine("Disenchant")
		local de = ns.Session.disenchanter()
		tt:AddLine(de and ("It goes to " .. UI.nameOf(de) .. ", without a +1.") or "Pick who disenchants, then it goes to them without a +1.", 1, 1, 1, true)
	end)
	frame.post = UI.button(frame, "Post to raid", 100, function()
		local e = selectedEntry()
		if e and e.rolls then ns.RollWindow.postRanking(ns.Session.ranked(e), e.link) end
	end)
	frame.post:SetPoint("BOTTOMRIGHT", -6, 4)
end

local function refreshPanel(isML)
	local p = frame.panel
	local e = isML and selectedEntry() or nil
	if not e then
		p.icon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
		p.name:SetText(GREY .. "No item|r")
		p.state:SetText(isML and "Loot a corpse: its items show up on the left." or "")
		p.timer:Hide()
		p.answers:SetText("")
		p.rollBtn:Hide()
		p.reroll:Hide()
		p.plusRow:Hide()
		p.list:setItems({}, "")
		p.list.box:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -22, 4)
		frame.award:Hide()
		frame.de:Hide()
		frame.post:Hide()
		return
	end
	p.icon:SetTexture(UI.itemIcon(e.itemID) or 134400)
	p.name:SetText(e.link or "")
	p.state:SetText(statusText(e))
	local open = rolling(e)
	p.timer:SetShown(open)
	if open then
		p.timer:SetMinMaxValues(0, e.rollLength or 30)
		p.timer:SetValue(math.max(0, (e.rollEndsAt or 0) - GetTime()))
	end
	local list = ns.Session.ranked(e)
	if e.rolls then
		local rolled, passed, waiting = ns.Rolls.answers(e.rolls, ns.myKey())
		local text = ("Rolled %d   Passed %d   "):format(#rolled, #passed)
		if open and #waiting == 0 and #rolled + #passed > 0 then
			text = text .. GREEN .. "Everyone has answered: you can stop the roll.|r"
		elseif #waiting > 0 then
			text = text .. ORANGE .. ("Waiting on %d: %s|r"):format(#waiting, table.concat(waiting, ", "))
		end
		p.answers:SetText(text)
	else
		p.answers:SetText(GREY .. "Not rolled yet.|r")
	end
	local busy = ns.Session.rolling()
	local handOut = canHandOut(e)
	p.rollBtn:SetShown(open or handOut)
	p.rollBtn:SetText(open and "Stop roll" or (e.rolls and "Roll again" or "Start roll"))
	p.rollBtn:SetEnabled(open or busy == nil)
	p.reroll:SetShown(handOut and e.rolls ~= nil and ns.Rolls.tiedForFirst(list))
	p.reroll:SetEnabled(busy == nil)
	local counting = ns.Raid.counting()
	local showPlus = counting and not e.done
	p.plusRow:SetShown(showPlus)
	if showPlus then
		p.plusMS:sync()
		p.plusOS:sync()
	end
	p.list.box:SetPoint("BOTTOMRIGHT", p, "BOTTOMRIGHT", -22, showPlus and 32 or 4)
	local empty
	if open then
		empty = "Waiting for guild members to roll."
	elseif e.rolls then
		empty = "Nobody rolled."
	elseif e.done then
		empty = ""
	else
		empty = "Start roll, or Disenchant if nobody needs it."
	end
	p.list:setItems(list, empty)
	p.list:showListColumn()
	frame.award:Show()
	frame.de:Show()
	frame.post:SetShown(e.rolls ~= nil)
	frame.award:SetEnabled(handOut and pickedRoll(e, list) ~= nil)
	frame.de:SetEnabled(handOut)
	frame.post:SetEnabled(#list > 0)
end

---------------------------------------------------------------------- the window

local function build()
	frame = CreateFrame("Frame", "PlusOneLootFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(780, 470)
	frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Bag_10")
	frame:SetTitle("PlusOne Loot")
	local pos = ns.db.ui.loot
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("CENTER", 0, 40)
	end
	frame:SetToplevel(true)
	frame:SetClampedToScreen(true)
	frame:EnableMouse(true)
	frame:SetMovable(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition()
	end)
	frame:Hide()

	frame.status = UI.label(frame, "GameFontHighlight")
	frame.status:SetPoint("TOPLEFT", 64, -30)
	frame.statusHover = CreateFrame("Frame", nil, frame)
	frame.statusHover:SetAllPoints(frame.status)
	UI.tooltip(frame.statusHover, function(tt)
		local check = ns.Session.isLootMaster() and ns.Sync.groupCheck()
		if check and check.state == "done" then
			if #check.differ > 0 then
				tt:AddLine("Different +1 data")
				tt:AddLine(ns.Sync.groupCheckNames(), 1, 0.53, 0, true)
				tt:AddLine("PlusOne synced with them, but their data still differs from yours. They may still be catching up. If they made changes you haven't seen, press Sync now in the PlusOne window.", 1, 1, 1, true)
				tt:AddLine(" ")
			elseif check.answered > 0 then
				tt:AddLine(("Your +1 data matched the raid's at %s (%d other%s with PlusOne)."):format(date("%H:%M", check.at), check.answered, check.answered == 1 and "" or "s"), 0.5, 0.82, 0.5, true)
				tt:AddLine(" ")
			end
		end
		tt:AddLine("Loot sessions")
		tt:AddLine("The group uses master loot. Loot a corpse and its items show up on the left. Pick one, Start roll, then Award: it goes straight to the winner and into the loot log. Or Disenchant: it goes to the disenchanter without a +1.", 1, 1, 1, true)
		tt:AddLine("Raiders roll with the PlusOne roll buttons or /roll.", 0.7, 0.7, 0.7, true)
	end)

	frame.toggle = UI.button(frame, "Start session", 120, function(self) LootWindow.startOrStop(self) end)
	frame.toggle:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -26)

	local deLabel = UI.label(frame, "GameFontNormalSmall", "Disenchanter")
	deLabel:SetPoint("TOPLEFT", 64, -58)
	frame.deLabel = deLabel
	frame.dePick = UI.dropdown(frame, 150, function(_, root)
		local function current() return ns.Session.disenchanter() or pendingDE end
		root:CreateRadio("Nobody", function() return current() == nil end, function() setDE(nil) end, "")
		for _, m in ipairs(groupMembers()) do
			root:CreateRadio(m.name, function(v) return current() == v end, function(v) setDE(v) end, m.key)
		end
	end)
	frame.dePick:SetPoint("LEFT", deLabel, "RIGHT", 6, 0)
	if frame.dePick.SetDefaultText then frame.dePick:SetDefaultText("Nobody") end

	local timeLabel = UI.label(frame, "GameFontNormalSmall", "Roll time")
	timeLabel:SetPoint("LEFT", frame.dePick, "RIGHT", 16, 0)
	frame.rollTime = UI.dropdown(frame, 100, function(_, root)
		root:CreateTitle("How long a roll runs")
		for _, secs in ipairs({ 15, 20, 30, 45, 60 }) do
			root:CreateRadio(secs .. " seconds", function(v) return (ns.db.settings.rollSeconds or 30) == v end,
				function(v)
					ns.db.settings.rollSeconds, ns.db.settings.rollSecondsPicked = v, true
					LootWindow.refresh()
				end, secs)
		end
	end)
	frame.rollTime:SetPoint("LEFT", timeLabel, "RIGHT", 6, 0)

	-- The items, on the left.
	frame.Inset:ClearAllPoints()
	frame.Inset:SetPoint("TOPLEFT", frame, "TOPLEFT", 4, -88)
	frame.Inset:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", LEFT_W + 4, 26)
	local headers = UI.columnHeaders(frame, COLS)
	headers:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 2, -3)
	headers:SetPoint("TOPRIGHT", frame.Inset, "TOPRIGHT", -22, -3)
	frame.list = UI.scrollList(frame, function(row)
		row.status = UI.label(row, "GameFontHighlightSmall")
		row.status:SetPoint("LEFT", row, "LEFT", COLS[2].x - 2, 0)
		row.status:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		row.status:SetWordWrap(false)
		row.item = UI.itemCell(row, COLS[1], function(self)
			if not self.itemID then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink("item:" .. self.itemID)
			GameTooltip:Show()
		end)
		row:SetScript("OnClick", function(self, mouse)
			local r = self.data
			if not r then return end
			if r.kind == "trade" then
				if mouse == "RightButton" then tradeMenu(self, r.t) else ns.Trade.open(r.t) end
				return
			end
			if mouse == "RightButton" then
				itemMenu(self, r.e)
			else
				LootWindow.select(r.e)
			end
		end)
	end, function(row, r)
		if r.kind == "trade" then
			row.item:setItem(r.t.itemID)
			row.status:SetText(("Trade to |cffffffff%s|r"):format(r.t.name))
			row.selectedTex:Hide()
		else
			local e = r.e
			row.item:setItem(e.itemID)
			row.status:SetText(statusText(e, true))
			row.selectedTex:SetShown(e.key == selectedKey)
		end
	end)
	frame.list.box:SetPoint("TOPLEFT", headers, "BOTTOMLEFT", 0, -2)
	frame.list.box:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -22, 4)

	frame.hint = UI.label(frame, "GameFontDisableSmall")
	frame.hint:SetPoint("BOTTOMLEFT", 12, 9)
	frame.hint:SetWidth(LEFT_W - 12)
	frame.hint:SetJustifyH("LEFT")

	buildPanel()

	frame:SetScript("OnUpdate", function(self, elapsed)
		self.tick = (self.tick or 0) + elapsed
		if self.tick < 0.25 then return end
		self.tick = 0
		local e = selectedKey and ns.Session.entry(selectedKey)
		if ns.Session.rolling() or (e and rolling(e)) then
			self.list:refreshRows()
			refreshPanel(ns.Session.isLootMaster())
		end
	end)
end

function LootWindow.refresh()
	if not frame or not frame:IsShown() then return end
	local active, isML = ns.Session.active(), ns.Session.isLootMaster()
	local info = ns.Session.info()
	if not active and not pendingDE then pendingDE = ns.Session.rememberedDE() end
	if isML then
		local open = 0
		for _, e in ipairs(ns.Session.items()) do if not e.done then open = open + 1 end end
		local check = ns.Sync.groupCheck()
		if not ns.Session.masterLoot() then
			frame.status:SetText(ORANGE .. "You're not the master looter.|r")
		elseif check and check.state == "checking" then
			frame.status:SetText(ORANGE .. "Checking the raid's +1 data...|r")
		elseif check and check.state == "syncing" then
			local who = check.partners[1] or "the raid"
			if #check.partners > 1 then who = ("%s and %d more"):format(who, #check.partners - 1) end
			frame.status:SetText(ORANGE .. "Syncing +1 data with " .. who .. "...|r")
		elseif check and check.state == "done" and #check.differ > 0 then
			frame.status:SetText(ORANGE .. ("Data differs from %d raider%s (hover)|r"):format(#check.differ, #check.differ == 1 and "" or "s"))
		else
			frame.status:SetText(("Loot session: %s%d to hand out|r"):format(open > 0 and ORANGE or GREEN, open))
		end
	elseif active then
		frame.status:SetText(("%s is running the loot session."):format(info.mlName or UI.nameOf(info.ml)))
	else
		frame.status:SetText(GREY .. "No loot session.|r")
	end
	frame.toggle:SetText(active and "End session" or "Start session")
	frame.toggle:SetShown(isML or not active)
	frame.toggle:SetEnabled(ns.iAmEditor())
	local de = ns.Session.disenchanter() or (not active and pendingDE) or nil
	frame.deLabel:SetText((isML or not active) and not de and (ORANGE .. "Disenchanter|r") or "Disenchanter")
	frame.dePick:SetEnabled(isML or not active)
	frame.dePick:GenerateMenu()
	frame.rollTime:GenerateMenu()
	frame.list:setItems(isML and rows() or {}, isML and "Loot a corpse: its items show up here." or
		"Start a loot session to hand out loot with PlusOne.\nGuild groups only: use Gargul when there are pugs.")
	refreshPanel(isML)
	if isML then
		frame.hint:SetText("Click an item to roll it. Right-click for more.")
	elseif not active then
		frame.hint:SetText("Needs master loot. If you lead the group, PlusOne makes you the master looter.")
	else
		frame.hint:SetText("")
	end
end

function LootWindow.show()
	if not ns.db then return end
	if not frame then build() end
	frame:Show()
	LootWindow.refresh()
end

function LootWindow.toggle()
	if frame and frame:IsShown() then frame:Hide() else LootWindow.show() end
end

function LootWindow.hide()
	if frame then frame:Hide() end
end

for _, event in ipairs({ "PLUSONE_SESSION", "PLUSONE_TRADES", "PLUSONE_ROLLS", "PLUSONE_RAID_MODE", "PLUSONE_GROUP_CHECK",
	"PLUSONE_LEDGER_CHANGED", "PLUSONE_WISHLIST", "GET_ITEM_INFO_RECEIVED" }) do
	ns.on(event, function() LootWindow.refresh() end)
end
