-- The master looter's window for a loot session: start or end it, pick the
-- disenchanter, and hand out the items of the corpses they open, plus the items
-- to trade. Opens by itself when a corpse has new items. /po session.

local _, ns = ...

local LootWindow = {}
ns.LootWindow = LootWindow

local UI = ns.UI
local frame
local pendingDE      -- the disenchanter picked before the session starts

local COLS = {
	{ key = "item", text = "Item", width = 200 },
	{ key = "status", text = "Status", width = 0 },
}

local GREY, ORANGE, GREEN, PURPLE = "|cff999999", "|cffff8800", "|cff7fd17f", "|cffb08fff"

local function savePosition()
	local point, _, relPoint, x, y = frame:GetPoint(1)
	ns.db.ui.loot = { point = point, relPoint = relPoint, x = x, y = y }
end

local function secondsLeft(t)
	return math.max(0, math.ceil(t - GetTime()))
end

-- The roll session of this item, if it's the one up now.
local function rollsOf(e)
	local s = ns.Rolls.session
	if s and s.lootKey == e.key then return s end
	return nil
end

local function firstRoll(e)
	local s = rollsOf(e)
	if not s then return nil end
	return ns.Rolls.ranked(s)[1]
end

local function statusText(e)
	local text
	local d = e.decision
	if e.state == "given" then
		local plus = e.plusOne and e.kind and (" (" .. ns.kindLabel(e.kind) .. ")") or ""
		text = GREEN .. "To " .. UI.nameOf(e.given) .. plus .. "|r"
	elseif e.state == "disenchanted" then
		text = PURPLE .. "Disenchanted by " .. UI.nameOf(e.given) .. "|r"
	elseif e.state == "gone" then
		text = GREY .. "Handed out without PlusOne|r"
	elseif e.state == "giving" then
		text = "Handing out..."
	elseif e.state == "waiting" and d and d.sent then
		text = ORANGE .. "Did " .. UI.nameOf(d.to) .. " get it? Loot the corpse or right-click|r"
	elseif e.state == "waiting" and d then
		text = ORANGE .. "To " .. UI.nameOf(d.to) .. ": loot the corpse to hand it out|r"
	elseif e.state == "rolling" or (e.state == "kept" and rollsOf(e) and rollsOf(e).open) then
		text = ("Rolling, %ds"):format(secondsLeft(e.rollEndsAt or 0))
	elseif e.state == "rolled" or (e.state == "kept" and rollsOf(e)) then
		local r = firstRoll(e)
		text = r and ("Rolled: |cffffffff%s|r first"):format(r.name) or "Rolled, nobody wants it"
		if e.state == "kept" then text = text .. GREY .. " (in your bags)|r" end
	elseif e.state == "kept" then
		text = "In your bags: roll it, then trade"
	else
		text = "On the corpse"
	end
	return text
end

local function rows()
	local out = {}
	local list = ns.Session.items()
	for i = #list, 1, -1 do out[#out + 1] = { kind = "item", e = list[i] } end
	for _, t in ipairs(ns.Trade.pending()) do out[#out + 1] = { kind = "trade", t = t } end
	return out
end
LootWindow.rows = rows

-- Group members by name, for the disenchanter and "Give to".
local function groupMembers()
	local out = {}
	for key in pairs(ns.Guild.groupKeys()) do out[#out + 1] = { key = key, name = UI.nameOf(key) } end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

local function give(e, key, kind, plusOne)
	ns.Session.give(e, key, kind, plusOne, "pick")
end

local function itemMenu(owner, e)
	local entries = { { title = true, text = e.link and e.link:match("|h%[(.-)%]|h") or "Item" } }
	if ns.Session.unsure(e) then
		local who = UI.nameOf(e.decision.to)
		entries[#entries + 1] = { text = who .. " got it: log it", fn = function() ns.Session.confirm(e, true) end }
		entries[#entries + 1] = { text = "It's still on the corpse", fn = function() ns.Session.confirm(e, false) end }
	elseif not e.done and e.state ~= "giving" then
		if e.state ~= "rolling" then
			entries[#entries + 1] = { text = "Roll it", fn = function() ns.Session.roll(e) end }
		end
		if rollsOf(e) then
			entries[#entries + 1] = { text = "Show the rolls", fn = function() ns.RollWindow.show() end }
		end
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
			text = de and ("Disenchant (" .. UI.nameOf(de) .. ")") or "Disenchant (pick a disenchanter first)",
			fn = function() if de then ns.Session.give(e, de, nil, false, "de") end end,
		}
		if e.state ~= "kept" then
			entries[#entries + 1] = { text = "Take it myself (trade it later)", fn = function() ns.Session.keep(e) end }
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

-- The main button of a row: what you'd do next with it.
local function primary(r)
	if r.kind == "trade" then return "Trade", function() ns.Trade.open(r.t) end end
	local e = r.e
	if e.done or e.state == "giving" then return nil end
	local s = rollsOf(e)
	if s and s.open then return "Rolls", function() ns.RollWindow.show() end end
	if e.state == "waiting" and e.decision then return nil end
	if (e.state == "rolled" or e.state == "kept") and firstRoll(e) then
		return "Award", function()
			local first = firstRoll(e)
			if first then ns.Session.give(e, first.key, first.kind or "M", first.kind ~= nil and ns.Raid.counting(), "award") end
		end
	end
	return "Roll", function() ns.Session.roll(e) end
end

local function build()
	frame = CreateFrame("Frame", "PlusOneLootFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(480, 400)
	frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_Bag_10")
	frame:SetTitle("PlusOne Loot")
	local pos = ns.db.ui.loot
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("CENTER", -260, 40)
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
	if ButtonFrameTemplate_HideButtonBar then ButtonFrameTemplate_HideButtonBar(frame) end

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
		tt:AddLine("The group uses master loot. Loot a corpse and its items show up here. Roll one, then Award: it goes straight to the winner and into the loot log. Or DE: it goes to the disenchanter without a +1.", 1, 1, 1, true)
		tt:AddLine("Raiders roll with the PlusOne roll buttons or /roll.", 0.7, 0.7, 0.7, true)
	end)

	frame.toggle = UI.button(frame, "Start session", 120, function()
		if ns.Session.active() then ns.Session.stop() else ns.Session.start(pendingDE) end
	end)
	frame.toggle:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -26)

	local deLabel = UI.label(frame, "GameFontNormalSmall", "Disenchanter")
	deLabel:SetPoint("TOPLEFT", 64, -50)
	frame.de = UI.dropdown(frame, 150, function(_, root)
		local function current() return ns.Session.disenchanter() or pendingDE end
		local function pick(key)
			if ns.Session.active() then ns.Session.setDisenchanter(key) else pendingDE = key end
			LootWindow.refresh()
		end
		root:CreateRadio("Nobody", function() return current() == nil end, function() pick(nil) end, "")
		for _, m in ipairs(groupMembers()) do
			root:CreateRadio(m.name, function(v) return current() == v end, function(v) pick(v) end, m.key)
		end
	end)
	frame.de:SetPoint("LEFT", deLabel, "RIGHT", 6, 0)
	if frame.de.SetDefaultText then frame.de:SetDefaultText("Nobody") end

	frame.rollTime = UI.dropdown(frame, 90, function(_, root)
		root:CreateTitle("How long a roll runs")
		for _, secs in ipairs({ 10, 15, 20, 30, 45, 60 }) do
			root:CreateRadio(secs .. " seconds", function(v) return (ns.db.settings.rollSeconds or 20) == v end,
				function(v) ns.db.settings.rollSeconds = v LootWindow.refresh() end, secs)
		end
	end)
	frame.rollTime:SetPoint("LEFT", frame.de, "RIGHT", 8, 0)

	local headers = UI.columnHeaders(frame, COLS)
	headers:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 2, -3)
	headers:SetPoint("TOPRIGHT", frame.Inset, "TOPRIGHT", -22, -3)
	frame.list = UI.scrollList(frame, function(row)
		row.status = UI.label(row, "GameFontHighlightSmall")
		row.status:SetPoint("LEFT", row, "LEFT", COLS[2].x - 2, 0)
		row.status:SetPoint("RIGHT", row, "RIGHT", -120, 0)
		row.status:SetWordWrap(false)
		row.go = UI.button(row, "Roll", 58, function(self)
			if self.action then self.action() end
		end)
		row.go:SetHeight(20)
		row.go:SetPoint("RIGHT", row, "RIGHT", -60, 0)
		row.deBtn = UI.button(row, "DE", 52, function()
			local r = row.data
			local de = ns.Session.disenchanter()
			if not de then ns.print("Pick a disenchanter first.") return end
			if r and r.kind == "item" then ns.Session.give(r.e, de, nil, false, "de") end
		end)
		row.deBtn:SetHeight(20)
		row.deBtn:SetPoint("RIGHT", row, "RIGHT", -4, 0)
		row.item = UI.itemCell(row, COLS[1], function(self)
			if not self.itemID then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetHyperlink("item:" .. self.itemID)
			GameTooltip:Show()
		end)
		row:SetScript("OnClick", function(self, mouse)
			local r = self.data
			if not r then return end
			if mouse == "RightButton" then
				if r.kind == "trade" then tradeMenu(self, r.t) else itemMenu(self, r.e) end
			end
		end)
	end, function(row, r)
		if r.kind == "trade" then
			row.item:setItem(r.t.itemID)
			row.status:SetText(("Trade to |cffffffff%s|r"):format(r.t.name))
			row.deBtn:Hide()
		else
			local e = r.e
			row.item:setItem(e.itemID)
			row.status:SetText(statusText(e))
			row.deBtn:SetShown(not e.done)
		end
		local text, action = primary(r)
		row.go.action = action
		row.go:SetShown(text ~= nil)
		if text then row.go:SetText(text) end
	end)
	frame.list.box:SetPoint("TOPLEFT", headers, "BOTTOMLEFT", 0, -2)
	frame.list.box:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -22, 4)

	frame.hint = UI.label(frame, "GameFontDisableSmall")
	frame.hint:SetPoint("BOTTOMLEFT", 12, 8)
	frame.hint:SetPoint("RIGHT", frame, "RIGHT", -12, 0)
	frame.hint:SetJustifyH("LEFT")

	frame:SetScript("OnUpdate", function(self, elapsed)
		self.tick = (self.tick or 0) + elapsed
		if self.tick < 0.5 then return end
		self.tick = 0
		self.list:refreshRows()
	end)
end

function LootWindow.refresh()
	if not frame or not frame:IsShown() then return end
	local active, isML = ns.Session.active(), ns.Session.isLootMaster()
	local info = ns.Session.info()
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
	frame.de:SetEnabled(isML or not active)
	frame.de:GenerateMenu()
	frame.rollTime:GenerateMenu()
	frame.list:setItems(rows(), isML and "Loot a corpse: its items show up here." or
		"Start a loot session to hand out loot with PlusOne.\nGuild groups only: use Gargul when there are pugs.")
	if isML then
		frame.hint:SetText("Roll an item (or DE it), then Award. Right-click an item for more.")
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
	"GET_ITEM_INFO_RECEIVED" }) do
	ns.on(event, function() LootWindow.refresh() end)
end
