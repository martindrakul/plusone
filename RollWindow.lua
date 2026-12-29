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
	{ key = "name", text = "Name", width = 130 },
	{ key = "roll", text = "Roll", width = 60 },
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

local function rollText(r)
	if r.forfeit then return r.roll .. " |cff999999(pass)|r" end
	if r.reroll then return ("%d |cffffd100(%d)|r"):format(r.roll, r.reroll) end
	return tostring(r.roll)
end
RollWindow.rollText = rollText

-- A ranked list of rolls under column headers, for this window and the loot window.
-- opts.list() gives the rolls best first, opts.selected(list) the picked one (or
-- nil), opts.select(key) picks one.
function RollWindow.newList(parent, opts)
	local headers = UI.columnHeaders(parent, COLS)
	local list = UI.scrollList(parent, function(row)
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
			if self.data then opts.select(self.data.key) end
		end)
	end, function(row, r)
		local all = opts.list()
		local index = 0
		for i, x in ipairs(all) do if x.key == r.key then index = i break end end
		row.rank:SetText(index)
		local extra = r.extra and (" |cffff8800(rolled %dx)|r"):format(r.extra + 1) or ""
		local tier = Rolls.tierName(r)
		if tier then extra = (" |cff999999(%s)|r"):format(tier) .. extra end
		row.name:SetText(UI.colorName(r.name, r.key) .. extra)
		row.roll:SetText(rollText(r))
		row.kind:SetText(kindText(r))
		row.wish:SetText(r.wishOrder and ("#" .. r.wishOrder) or "")
		row.plus:SetText(r.plusOnes and ("+" .. r.plusOnes) or "")
		local sel = opts.selected(all)
		row.selectedTex:SetShown(sel ~= nil and sel.key == r.key)
		row.bg:SetShown(index == 1 and r.kind ~= nil and not (sel and sel.key == r.key))
	end)
	list.box:SetPoint("TOPLEFT", headers, "BOTTOMLEFT", 0, -2)
	list.headers = headers
	function list:showListColumn()
		local h = headers.buttons and headers.buttons[5]
		if h then h:SetText(ns.Wishlist.enabled() and "List" or "") end
	end
	return list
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
	local logged = s.itemID and Ledger.recentAward(r.key, s.itemID, 600)
	if logged and logged.d > 0 then
		ns.print(("%s already got a +1 for this item."):format(r.name))
		return
	end
	if logged then
		-- Already logged without a +1 (Gargul's award with its +1 box unticked, say):
		-- that entry becomes the +1, so the item isn't logged twice.
		ns.Actions.setPlusOne(logged.id, true, kind, true)
		return
	end
	local e = ns.Actions.adjust(r.name, kind, 1, { itemID = s.itemID })
	-- The item is in our bags (taken from a loot session): it goes by trade.
	if e and s.itemID and ns.Session.isLootMaster() and r.key ~= ns.myKey()
		and ns.Trade.findInBags(s.itemID, {}) then
		ns.Trade.queue(s.item, r.key, r.name)
	end
end

local function chat(msg)
	local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
	if fn then pcall(fn, msg, ns.inRaid() and "RAID" or "PARTY") end
end

-- Post the top of a ranking to the raid. list defaults to the rolls up now.
function RollWindow.postRanking(list, item)
	local s = Rolls.session
	if not ns.inGroup() then return end
	if ns.lockdown() then ns.print("Chat is locked during this fight.") return end
	list = list or Rolls.ranked()
	item = item or (s and s.item)
	if #list == 0 then ns.print("Nobody in the guild has rolled yet.") return end
	local parts = {}
	for i = 1, math.min(4, #list) do
		local r = list[i]
		local kind = (r.kind == "M" and "MS") or (r.kind == "O" and "OS") or (r.lo .. "-" .. r.hi)
		local plus = r.plusOnes and (" +" .. r.plusOnes) or ""
		local wish = r.wishOrder and (" list #" .. r.wishOrder) or ""
		local reroll = r.reroll and r.reroll > 0 and (" reroll " .. r.reroll) or ""
		local tier = Rolls.tierName(r)
		local name = tier and ("%s (%s)"):format(r.name, tier) or r.name
		parts[#parts + 1] = ("%d) %s %d%s %s%s%s"):format(i, name, r.roll, reroll, kind, wish, plus)
	end
	local head = item and ("Ranking for %s: "):format(item) or "Ranking: "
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

	frame.list = RollWindow.newList(frame, {
		list = function() return Rolls.ranked() end,
		selected = selected,
		select = function(key)
			selectedKey = key
			RollWindow.refresh()
		end,
	})
	frame.headers = frame.list.headers
	frame.headers:SetPoint("TOPLEFT", frame.Inset, "TOPLEFT", 2, -3)
	frame.headers:SetPoint("TOPRIGHT", frame.Inset, "TOPRIGHT", -22, -3)
	frame.list.box:SetPoint("BOTTOMRIGHT", frame.Inset, "BOTTOMRIGHT", -22, 4)

	frame.giveMS = UI.button(frame, "Give MS +1", 104, function() give("M") end)
	frame.giveMS:SetPoint("BOTTOMLEFT", 4, 4)
	frame.giveOS = UI.button(frame, "Give OS +1", 104, function() give("O") end)
	frame.giveOS:SetPoint("LEFT", frame.giveMS, "RIGHT", 0, 0)
	frame.post = UI.button(frame, "Post to raid", 110, function() RollWindow.postRanking() end)
	frame.post:SetPoint("BOTTOMRIGHT", -6, 4)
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
	local tie = Rolls.tiedForFirst(list) and "  |cffff4040Tie for first: reroll|r" or ""
	frame.status:SetText(("%s   MS %d-%d  OS %d-%d%s"):format(state, cfg.msMin, cfg.msMax, cfg.osMin, cfg.osMax, tie))
	frame.list:setItems(list, s and "Waiting for guild members to roll." or "No item is up.")
	frame.list:showListColumn()
	local editor = ns.iAmEditor()
	local counting = ns.Raid.counting()
	local sel = selected(list)
	frame.giveMS:SetShown(editor and counting)
	frame.giveOS:SetShown(editor and counting)
	frame.post:SetShown(editor)
	frame.giveMS:SetEnabled(sel ~= nil)
	frame.giveOS:SetEnabled(sel ~= nil)
	frame.mode:SetShown(editor and ns.inGroup())
	frame.mode:GenerateMenu()
	if not counting then
		frame.hint:SetText("|cffff8800This raid doesn't count +1s.|r Ranked by roll only.")
	elseif ns.Session.isLootMaster() then
		frame.hint:SetText("Loot session items are rolled and awarded in the loot window.")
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
		-- The loot master of a session sees the rolls in the loot window instead.
		if wanted() and ns.Guild.isGuildGroup() and not ns.Session.isLootMaster() then RollWindow.show() end
	end
	RollWindow.refresh()
end)

ns.on("PLUSONE_LEDGER_CHANGED", function() RollWindow.refresh() end)
ns.on("PLUSONE_RAID_MODE", function() RollWindow.refresh() end)
ns.on("GET_ITEM_INFO_RECEIVED", function() RollWindow.refresh() end)
