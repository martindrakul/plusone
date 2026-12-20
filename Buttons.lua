-- Two small buttons.
--
-- The minimap button: left-click opens PlusOne, right-click offers the loot window and
-- showing or hiding the loot session button. Drag it around the minimap.
--
-- The loot session button: a floating button you can drag anywhere, for those who can
-- run loot sessions. Left-click opens or closes the loot window; right-click can hide
-- it. It doesn't start or end sessions, so a stray click can't end one. Its border
-- glows green while a session runs, with the number of items still to hand out.

local _, ns = ...

local Buttons = {}
ns.Buttons = Buttons

local ICON = "Interface\\Icons\\INV_Misc_Note_02"
local LOOT_ICON = "Interface\\Icons\\INV_Misc_Bag_10"

local mini, float

local function miniSettings()
	local s = ns.db.ui.minimap
	if type(s) ~= "table" then
		s = { angle = 200 }
		ns.db.ui.minimap = s
	end
	return s
end

local function floatSettings()
	local s = ns.db.ui.lootButton
	if type(s) ~= "table" then
		s = {}
		ns.db.ui.lootButton = s
	end
	return s
end

local function sessionLine()
	if not ns.Session.active() then return "|cff999999No loot session running.|r" end
	if ns.Session.isLootMaster() then
		local open = 0
		for _, e in ipairs(ns.Session.items()) do if not e.done then open = open + 1 end end
		return ("|cff7fd17fYour loot session is running:|r %d to hand out."):format(open)
	end
	local info = ns.Session.info()
	return ("|cff7fd17f%s is running a loot session.|r"):format(info.mlName or ns.UI.nameOf(info.ml))
end

---------------------------------------------------------------------- the loot session button

local function canRunSessions()
	return ns.Ledger.ready() and ns.iAmEditor()
end

function Buttons.lootButtonShown()
	return floatSettings().hidden ~= true
end

local function floatMenu(owner)
	ns.UI.menu(owner, {
		{ title = true, text = "Loot session button" },
		{ text = "Hide this button", fn = function() Buttons.setLootButton(false) end },
	})
end

local function buildFloat()
	float = CreateFrame("Button", "PlusOneLootButton", UIParent)
	float:SetSize(38, 38)
	float:SetFrameStrata("MEDIUM")
	float:SetClampedToScreen(true)
	float:SetMovable(true)
	float:EnableMouse(true)
	float:RegisterForDrag("LeftButton")
	float:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	local s = floatSettings()
	if s.point then
		float:SetPoint(s.point, UIParent, s.relPoint or s.point, s.x or 0, s.y or 0)
	else
		float:SetPoint("CENTER", UIParent, "CENTER", 0, -180)
	end

	float.icon = float:CreateTexture(nil, "ARTWORK")
	float.icon:SetPoint("TOPLEFT", 2, -2)
	float.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	float.icon:SetTexture(LOOT_ICON)
	float.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	local border = float:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Buttons\\UI-Quickslot2")
	border:SetSize(64, 64)
	border:SetPoint("CENTER", 0, -1)
	float:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	float:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
	-- Glows green while a session runs.
	float.glow = float:CreateTexture(nil, "OVERLAY", nil, 1)
	float.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
	float.glow:SetBlendMode("ADD")
	float.glow:SetVertexColor(0.3, 1, 0.3)
	float.glow:SetSize(70, 70)
	float.glow:SetPoint("CENTER")
	float.glow:Hide()
	float.count = float:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
	float.count:SetPoint("BOTTOMRIGHT", -2, 2)

	float:SetScript("OnDragStart", function(self)
		GameTooltip:Hide()
		self:StartMoving()
	end)
	float:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relPoint, x, y = self:GetPoint(1)
		local fs = floatSettings()
		fs.point, fs.relPoint, fs.x, fs.y = point, relPoint, x, y
	end)
	float:SetScript("OnClick", function(self, mouse)
		if mouse == "RightButton" then floatMenu(self) else ns.LootWindow.toggle() end
	end)
	ns.UI.tooltip(float, function(tt)
		tt:AddLine("PlusOne loot session")
		tt:AddLine(sessionLine(), 1, 1, 1, true)
		tt:AddLine(" ")
		tt:AddLine("Left-click: open or close the loot window", 0.7, 0.7, 0.7)
		tt:AddLine("Drag: move it", 0.7, 0.7, 0.7)
		tt:AddLine("Right-click: hide it", 0.7, 0.7, 0.7)
	end)
end

function Buttons.refreshLootButton()
	if not ns.db then return end
	local want = Buttons.lootButtonShown() and canRunSessions()
	if not want then
		if float then float:Hide() end
		return
	end
	if not float then buildFloat() end
	float:Show()
	local active, mine = ns.Session.active(), ns.Session.isLootMaster()
	float.glow:SetShown(active)
	local open = 0
	if mine then
		for _, e in ipairs(ns.Session.items()) do if not e.done then open = open + 1 end end
	end
	float.count:SetText(open > 0 and tostring(open) or "")
	float.icon:SetDesaturated(not active)
end

function Buttons.setLootButton(show)
	floatSettings().hidden = not show
	Buttons.refreshLootButton()
	if show and not canRunSessions() then
		ns.print("The loot session button is only for those who can change +1s.")
	elseif not show then
		ns.print("Loot session button hidden. Bring it back from the minimap button, or with /po lootbutton.")
	end
end

---------------------------------------------------------------------- the minimap button

local function placeMini()
	local s = miniSettings()
	local angle = math.rad(s.angle or 200)
	local x, y = math.cos(angle), math.sin(angle)
	local w = ((Minimap:GetWidth() or 140) / 2) + 5
	local h = ((Minimap:GetHeight() or 140) / 2) + 5
	local shape = GetMinimapShape and GetMinimapShape() or "ROUND"
	if shape == "SQUARE" then
		-- Along the square's edge instead of the circle.
		local m = math.max(math.abs(x), math.abs(y))
		if m > 0 then x, y = x / m, y / m end
	end
	mini:ClearAllPoints()
	mini:SetPoint("CENTER", Minimap, "CENTER", x * w, y * h)
end

local function miniMenu(owner)
	local entries = { { title = true, text = "PlusOne" } }
	entries[#entries + 1] = { text = "Open PlusOne", fn = function() ns.UI.show() end }
	entries[#entries + 1] = { text = "Loot window", fn = function() ns.LootWindow.show() end }
	if canRunSessions() then
		if Buttons.lootButtonShown() then
			entries[#entries + 1] = { text = "Hide the loot session button", fn = function() Buttons.setLootButton(false) end }
		else
			entries[#entries + 1] = { text = "Show the loot session button", fn = function() Buttons.setLootButton(true) end }
		end
	end
	entries[#entries + 1] = { divider = true }
	entries[#entries + 1] = { text = "Hide this minimap button", fn = function() Buttons.setMinimap(false) end }
	ns.UI.menu(owner, entries)
end

local function buildMini()
	if not Minimap then return end
	mini = CreateFrame("Button", "PlusOneMinimapButton", Minimap)
	mini:SetSize(31, 31)
	mini:SetFrameStrata("MEDIUM")
	mini:SetFrameLevel(8)
	mini:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	mini:RegisterForDrag("LeftButton")
	mini:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local bg = mini:CreateTexture(nil, "BACKGROUND")
	bg:SetSize(20, 20)
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetPoint("TOPLEFT", 7, -5)
	local icon = mini:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetTexture(ICON)
	icon:SetPoint("TOPLEFT", 7, -6)
	local border = mini:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetPoint("TOPLEFT")

	mini:SetScript("OnClick", function(self, mouse)
		if mouse == "RightButton" then miniMenu(self) else ns.UI.toggle() end
	end)
	mini:SetScript("OnDragStart", function(self)
		GameTooltip:Hide()
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local px, py = GetCursorPosition()
			local scale = Minimap:GetEffectiveScale()
			if not (mx and px and scale) then return end
			px, py = px / scale, py / scale
			miniSettings().angle = math.deg(math.atan2(py - my, px - mx)) % 360
			placeMini()
		end)
	end)
	mini:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	ns.UI.tooltip(mini, function(tt)
		tt:AddLine("PlusOne")
		if ns.Ledger.ready() then
			local ms, os = ns.Ledger.counts(ns.myKey())
			tt:AddLine(("Your +1s: MS +%d   OS +%d"):format(ms, os), 1, 1, 1)
		end
		tt:AddLine(sessionLine(), 1, 1, 1, true)
		tt:AddLine(" ")
		tt:AddLine("Left-click: open PlusOne", 0.7, 0.7, 0.7)
		tt:AddLine("Right-click: loot window and buttons", 0.7, 0.7, 0.7)
		tt:AddLine("Drag: move it around the minimap", 0.7, 0.7, 0.7)
	end)
	placeMini()
end

function Buttons.minimapShown()
	return miniSettings().hide ~= true
end

function Buttons.refreshMinimap()
	if not ns.db then return end
	if not Buttons.minimapShown() then
		if mini then mini:Hide() end
		return
	end
	if not mini then buildMini() end
	if mini then mini:Show() end
end

function Buttons.setMinimap(show)
	miniSettings().hide = not show
	Buttons.refreshMinimap()
	if not show then ns.print("Minimap button hidden. Bring it back with /po minimap.") end
end

---------------------------------------------------------------------- events

ns.on("PLUSONE_LOADED", function()
	Buttons.refreshMinimap()
end)

for _, event in ipairs({ "PLUSONE_GUILD_READY", "PLUSONE_SESSION", "PLUSONE_LEDGER_CHANGED", "PLUSONE_ROSTER" }) do
	ns.on(event, function() Buttons.refreshLootButton() end)
end
