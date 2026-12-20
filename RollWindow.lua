-- The roll window: rolls for the current item, ranked with each roller's +1s.
-- Only guild members' rolls are listed; anyone else in the group is ignored.

local _, ns = ...

local RollWindow = {}
ns.RollWindow = RollWindow

local UI, Rolls, Ledger = ns.UI, ns.Rolls, ns.Ledger

local frame
local selectedKey

local COLS = {
	{ key = "rank", text = "#", width = 30 },
	{ key = "name", text = "Name", width = 140 },
	{ key = "roll", text = "Roll", width = 50 },
	{ key = "kind", text = "Spec", width = 50 },
	{ key = "wish", text = "List", width = 50 },
	{ key = "plus", text = "+1s", width = 0 },
}

local function savePosition()
	local point, _, relPoint, x, y = frame:GetPoint(1)
	ns.db.ui.rolls = { point = point, relPoint = relPoint, x = x, y = y }
end

local function kindText(r)
	if r.kind == "M" then return "|cff7fd17fMS|r" end
	if r.kind == "O" then return "|cff7fb3ffOS|r" end
	return ("|cff777777%d-%d|r"):format(r.lo, r.hi)
end

local function selected(list)
	if selectedKey then
		for _, r in ipairs(list) do if r.key == selectedKey then return r end end
	end
	return list[1]
end

local function give(kind)
	local s = Rolls.session
	local list = Rolls.ranked()
	local r = selected(list)
	if not s or not r then return end
	if s.itemID and Ledger.recentAward(r.key, s.itemID, 600) then
		ns.print(("%s already got this item in the last 10 minutes."):format(r.name))
		return
	end
	local e = ns.Actions.adjust(r.name, kind, 1, { itemID = s.itemID })
	-- Running a loot session and the item is in our bags: it goes by trade.
	if e and s.itemID and ns.Session.isLootMaster() and r.key ~= ns.myKey()
		and ns.Trade.findInBags(s.itemID, {}) then
		ns.Trade.queue(s.item, r.key, r.name)
	end
end

-- Loot sessions: the winner's +1 is picked by hand (MS +1 or OS +1). Nothing
-- picked means no +1: quest items, recipes and the like. It starts unticked for
-- every item.
local awardPlus, awardPlusFor

local function plusChoice()
	if awardPlusFor ~= Rolls.session then
		awardPlus, awardPlusFor = nil, Rolls.session
	end
	return awardPlus
end

local function setPlusChoice(kind)
	plusChoice()
	awardPlus = kind
	RollWindow.refresh()
end

-- Loot sessions: hand the item to whoever is selected (or first), with the +1
-- that's ticked, or none.
local function award()
	local s = Rolls.session
	local e = ns.Session.entryForRolls(s)
	local r = selected(Rolls.ranked())
	if not e or not r then return end
	local plus = plusChoice()
	ns.Session.give(e, r.key, plus or r.kind or "M", plus ~= nil and ns.Raid.counting(), "award")
	RollWindow.refresh()
end

local function disenchant()
	local e = ns.Session.entryForRolls(Rolls.session)
	local de = ns.Session.disenchanter()
	if not e then return end
	if not de then ns.print("Pick a disenchanter first (/po session).") return end
	ns.Session.give(e, de, nil, false, "de")
	RollWindow.refresh()
end

local function chat(msg)
	local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	if fn then pcall(fn, msg, ns.inRaid() and "RAID" or "PARTY") end
end

function RollWindow.postRanking()
	local s = Rolls.session
	if not s or not ns.inGroup() then return end
	if ns.lockdown() then ns.print("Chat is locked during this fight.") return end
	local list = Rolls.ranked()
	if #list == 0 then ns.print("Nobody in the guild has rolled yet.") return end
	local parts = {}
	for i = 1, math.min(4, #list) do
		local r = list[i]
		local kind = (r.kind == "M" and "MS") or (r.kind == "O" and "OS") or (r.lo .. "-" .. r.hi)
		local plus = r.plusOnes and (" +" .. r.plusOnes) or ""
		local wish = r.wishOrder and (" list #" .. r.wishOrder) or ""
		parts[#parts + 1] = ("%d) %s %d %s%s%s"):format(i, r.name, r.roll, kind, wish, plus)
	end
	local head = ("PlusOne %s: "):format(s.item or "ranking")
	local msg = head .. table.concat(parts, ", ")
	while #msg > 250 and #parts > 1 do
		parts[#parts] = nil
		msg = head .. table.concat(parts, ", ")
	end
	chat(msg)
end

local function build()
	frame = CreateFrame("Frame", "PlusOneRollFrame", UIParent, "ButtonFrameTemplate")
	frame:SetSize(400, 380)
	frame:SetPortraitToAsset("Interface\\Icons\\INV_Misc_QuestionMark")
	frame:SetTitle("Rolls")
	local pos = ns.db.ui.rolls
	if pos and pos.point then
		frame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		frame:SetPoint("CENTER", 280, 60)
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

	-- Hovering the portrait shows the item.
	frame.item = CreateFrame("Button", nil, frame)
	frame.item:SetPoint("TOPLEFT", -4, 6)
	frame.item:SetSize(58, 58)
	frame.item:SetFrameLevel(frame:GetFrameLevel() + 500)
	frame.item:SetScript("OnEnter", function(self)
		local s = Rolls.session
		if not s or not s.itemID then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink("item:" .. s.itemID)
		GameTooltip:Show()
	end)
	frame.item:SetScript("OnLeave", function() GameTooltip:Hide() end)
	frame.item:SetScript("OnClick", function()
		local s = Rolls.session
		if s and s.item and IsModifiedClick and IsModifiedClick("CHATLINK") then
			local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
			if insert then insert(s.item) end
		end
	end)

	frame.status = UI.label(frame, "GameFontHighlightSmall")
	frame.status:SetPoint("TOPLEFT", 64, -30)
	frame.status:SetPoint("RIGHT", frame, "RIGHT", -110, 0)
	frame.hint = UI.label(frame, "GameFontDisableSmall")
	frame.hint:SetPoint("TOPLEFT", 64, -44)
	frame.hint:SetPoint("RIGHT", frame, "RIGHT", -12, 0)

	frame.mode = UI.dropdown(frame, 96, function(_, root)
		root:CreateTitle("Does this raid count +1s?")
		root:CreateRadio("+1s on", function() return ns.Raid.counting() end, function() ns.Raid.choose(true) end, true)
		root:CreateRadio("+1s off", function() return not ns.Raid.counting() end, function() ns.Raid.choose(false) end, false)
	end)
	frame.mode:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -28)

	local headers = UI.columnHeaders(frame, COLS)
	frame.headers = headers
	headers:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 2, -3)
	headers:SetPoint("TOPRIGHT", frame.Inset, "TOPRIGHT", -22, -3)
	frame.list = UI.scrollList(frame, function(row)
		row.bg = row:CreateTexture(nil, "BACKGROUND", nil, -1)
		row.bg:SetAllPoints()
		row.bg:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
		row.bg:SetBlendMode("ADD")
		row.bg:SetVertexColor(0.2, 0.8, 0.2, 0.35)
		row.bg:Hide()
		local function cell(col, font, justify)
			local fs = UI.label(row, font or "GameFontHighlightSmall")
			fs:SetPoint("LEFT", row, "LEFT", col.x - 2, 0)
			if col.width > 0 then fs:SetWidth(col.width - 10) else fs:SetPoint("RIGHT", row, "RIGHT", -4, 0) end
			if justify then fs:SetJustifyH(justify) end
			return fs
		end
		row.rank = cell(COLS[1], "GameFontDisableSmall", "CENTER")
		row.name = cell(COLS[2])
		row.roll = cell(COLS[3], "GameFontHighlight", "CENTER")
		row.kind = cell(COLS[4], "GameFontHighlightSmall", "CENTER")
		row.wish = cell(COLS[5], "GameFontNormalSmall", "CENTER")
		row.plus = cell(COLS[6])
		row:SetScript("OnClick", function(self)
			if self.data then
				selectedKey = self.data.key
				RollWindow.refresh()
			end
		end)
	end, function(row, r)
		local list = Rolls.ranked()
		local index = 0
		for i, x in ipairs(list) do if x.key == r.key then index = i break end end
		row.rank:SetText(index)
		local extra = r.extra and (" |cffff8800(rolled %dx)|r"):format(r.extra + 1) or ""
		row.name:SetText(UI.colorName(r.name, r.key) .. extra)
		row.roll:SetText(r.roll)
		row.kind:SetText(kindText(r))
		row.wish:SetText(r.wishOrder and ("#" .. r.wishOrder) or "")
		row.plus:SetText(r.plusOnes and ("+" .. r.plusOnes) or "")
		local sel = selected(list)
		row.selectedTex:SetShown(sel ~= nil and sel.key == r.key)
		row.bg:SetShown(index == 1 and r.kind ~= nil and not (sel and sel.key == r.key))
	end)
	frame.list.box:SetPoint("TOPLEFT", headers, "BOTTOMLEFT", 0, -2)
	frame.list.box:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -22, 4)

	frame.giveMS = UI.button(frame, "Give MS +1", 104, function() give("M") end)
	frame.giveMS:SetPoint("BOTTOMLEFT", 4, 4)
	frame.giveOS = UI.button(frame, "Give OS +1", 104, function() give("O") end)
	frame.giveOS:SetPoint("LEFT", frame.giveMS, "RIGHT", 0, 0)
	frame.post = UI.button(frame, "Post to raid", 110, function() RollWindow.postRanking() end)
	frame.post:SetPoint("BOTTOMRIGHT", -6, 4)
	-- Loot sessions: hand the item out straight away.
	frame.award = UI.button(frame, "Award", 104, award)
	frame.award:SetPoint("BOTTOMLEFT", 4, 4)
	UI.tooltip(frame.award, function(tt)
		tt:AddLine("Award")
		tt:AddLine("The selected player (or the first one) gets the item straight from the boss.", 1, 1, 1, true)
		local plus = plusChoice()
		if plus and ns.Raid.counting() then
			tt:AddLine(("With an %s +1."):format(ns.kindLabel(plus)), 0.5, 0.82, 0.5, true)
		else
			tt:AddLine("Without a +1. Tick MS +1 or OS +1 above for one.", 1, 0.53, 0, true)
		end
	end)
	-- The +1 for the winner, above the buttons. Nothing ticked: no +1.
	frame.plusRow = CreateFrame("Frame", nil, frame)
	frame.plusRow:SetPoint("BOTTOMLEFT", 10, 28)
	frame.plusRow:SetPoint("RIGHT", frame, "RIGHT", -10, 0)
	frame.plusRow:SetHeight(26)
	local plusLabel = frame.plusRow:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	plusLabel:SetPoint("LEFT", 0, 0)
	plusLabel:SetText("+1 for the winner:")
	frame.plusMS = UI.checkbox(frame.plusRow, "MS +1", function() return plusChoice() == "M" end,
		function(v) setPlusChoice(v and "M" or nil) end)
	frame.plusMS:SetPoint("LEFT", plusLabel, "RIGHT", 8, 0)
	frame.plusOS = UI.checkbox(frame.plusRow, "OS +1", function() return plusChoice() == "O" end,
		function(v) setPlusChoice(v and "O" or nil) end)
	frame.plusOS:SetPoint("LEFT", frame.plusMS, "RIGHT", 62, 0)
	frame.plusNone = frame.plusRow:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	frame.plusNone:SetPoint("LEFT", frame.plusOS, "RIGHT", 62, 0)
	frame.plusNone:SetText("none ticked: no +1")
	frame.de = UI.button(frame, "Disenchant", 104, disenchant)
	frame.de:SetPoint("LEFT", frame.award, "RIGHT", 0, 0)
	UI.tooltip(frame.de, function(tt)
		tt:AddLine("Disenchant")
		local de = ns.Session.disenchanter()
		tt:AddLine(de and ("Nobody wants it: it goes to " .. UI.nameOf(de) .. ", without a +1.") or "Pick a disenchanter first (/po session).", 1, 1, 1, true)
	end)
	frame:SetScript("OnUpdate", function(self, elapsed)
		self.tick = (self.tick or 0) + elapsed
		if self.tick < 0.5 then return end
		self.tick = 0
		local s = Rolls.session
		if s and s.open and s.endsAt then RollWindow.refresh() end
	end)
end

function RollWindow.refresh()
	if not frame or not frame:IsShown() then return end
	local s = Rolls.session
	local list = Rolls.ranked()
	local icon = s and s.itemID and UI.itemIcon(s.itemID)
	frame:SetPortraitToAsset(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
	frame:SetTitle(s and s.item or "No item up")
	local cfg = Ledger.config()
	local state = (s and s.open) and "|cff7fd17fWatching rolls|r" or "|cff999999Closed|r"
	if s and s.open and s.endsAt then
		state = ("|cff7fd17fRolling, %ds left|r"):format(math.max(0, math.ceil(s.endsAt - GetTime())))
	end
	local entry = ns.Session.entryForRolls(s)
	if entry and entry.done then
		if entry.state == "disenchanted" then
			state = ("|cffb08fffDisenchanted by %s|r"):format(UI.nameOf(entry.given))
		elseif entry.state == "gone" then
			state = "|cff999999Handed out without PlusOne|r"
		else
			state = ("|cff7fd17fAwarded to %s|r"):format(UI.nameOf(entry.given))
		end
	elseif entry and entry.state == "giving" then
		state = "|cff7fd17fHanding out...|r"
	elseif entry and entry.state == "waiting" and entry.decision then
		state = ("|cffff8800To %s: open the corpse|r"):format(UI.nameOf(entry.decision.to))
	end
	local tie = Rolls.tiedForFirst(list) and "  |cffff4040Tie for first: reroll|r" or ""
	frame.status:SetText(("%s   MS %d-%d  OS %d-%d%s"):format(state, cfg.msMin, cfg.msMax, cfg.osMin, cfg.osMax, tie))
	frame.list:setItems(list, s and "Waiting for guild members to roll." or "No item is up.")
	local listHeader = frame.headers.buttons and frame.headers.buttons[5]
	if listHeader then listHeader:SetText(ns.Wishlist.enabled() and "List" or "") end
	local editor = ns.iAmEditor()
	local counting = ns.Raid.counting()
	local sel = selected(list)
	local sessionItem = entry ~= nil and ns.Session.isLootMaster()
	frame.giveMS:SetShown(editor and counting and not sessionItem)
	frame.giveOS:SetShown(editor and counting and not sessionItem)
	frame.award:SetShown(sessionItem)
	frame.de:SetShown(sessionItem)
	local canGive = sessionItem and not entry.done and entry.state ~= "giving"
		and not (entry.state == "waiting" and entry.decision and entry.decision.sent)
	frame.award:SetEnabled(canGive and sel ~= nil)
	frame.de:SetEnabled(canGive)
	-- The +1 row only for session items in a raid that counts +1s; the list makes room.
	local showPlus = sessionItem and counting and not entry.done
	frame.plusRow:SetShown(showPlus)
	if showPlus then
		frame.plusMS:sync()
		frame.plusOS:sync()
	end
	frame.Inset:SetPoint("BOTTOMRIGHT", -6, showPlus and 56 or 26)
	frame.post:SetShown(editor)
	frame.giveMS:SetEnabled(sel ~= nil)
	frame.giveOS:SetEnabled(sel ~= nil)
	frame.mode:SetShown(editor and ns.inGroup())
	frame.mode:GenerateMenu()
	if not counting then
		frame.hint:SetText("|cffff8800This raid doesn't count +1s.|r Ranked by roll only.")
	elseif sessionItem then
		frame.hint:SetText("Pick a row (or leave the first), tick the +1 if it gets one, then Award.")
	elseif editor then
		if ns.GargulBridge.available() and ns.db.settings.autoGargul then
			frame.hint:SetText("Award with Gargul and it's logged for you.")
		else
			frame.hint:SetText("Pick a row, then give the +1.")
		end
	elseif ns.Wishlist.available() then
		frame.hint:SetText("Wishlists first, then main spec by fewest +1s, then highest roll.")
	else
		frame.hint:SetText("Main spec first, then fewest +1s, then highest roll.")
	end
end

function RollWindow.show()
	if not ns.db then return end
	if not frame then build() end
	frame:Show()
	RollWindow.refresh()
end

function RollWindow.hide()
	if frame then frame:Hide() end
end

local function wanted()
	local mode = ns.db and ns.db.settings.rollWindow
	if mode == "everyone" then return true end
	if mode == "officers" then return ns.iAmEditor() end
	return false
end

ns.on("PLUSONE_ROLLS", function(what)
	if what == "start" then
		selectedKey = nil
		-- In a pug (led by someone outside the guild) it stays closed; /po roll still opens it.
		if wanted() and ns.Guild.isGuildGroup() then RollWindow.show() end
	end
	RollWindow.refresh()
end)

ns.on("PLUSONE_LEDGER_CHANGED", function() RollWindow.refresh() end)
ns.on("PLUSONE_RAID_MODE", function() RollWindow.refresh() end)
ns.on("GET_ITEM_INFO_RECEIVED", function() RollWindow.refresh() end)
