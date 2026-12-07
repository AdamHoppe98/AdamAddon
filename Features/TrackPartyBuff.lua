local addonName, ns = ...

-- Track party buff: a buff (Thorns, say) that should be on your party's tanks. Each
-- tank (a party member with the tank role) gets an icon with their name: normal while
-- the buff is up, red and blinking while it has fallen off, and a chat message when it
-- does. With no tank in the party nothing is shown.
--
-- The tracked buff is one spell ID or a list of them; any one of them counts.
--
-- Checking: by spell ID, then by the spell's name (so any rank counts). Aura data of
-- other units can be secret while restrictions are on (combat, encounters...), so the
-- tanks are only checked outside combat; in combat each one keeps its last known state.
--
-- The icons hang off a handle (one icon in size) that Unlock frames moves; it's only
-- visible while unlocked, and then a sample tank shows.

local TrackPartyBuff = ns:RegisterModule("TrackPartyBuff", {
	title = "Track Party Buff",
	order = 27.6,
	defaults = {
		enabled = true,
		spells = {},      -- spell IDs; having any one of them counts
		size = 40,
		spacing = 8,
		alert = true,     -- blink and print a message when the buff is missing
		position = nil,   -- { x, y } handle centre from the screen centre; nil = default
	},
})

local DEFAULT_POSITION = { 0, 200 }
local ROW_HEIGHT = 22
local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local ICON_CROP = 0.08
local PARTY_UNITS = { "party1", "party2", "party3", "party4" }

local handle
local cells = {}        -- pool of tank cells, reused in order
local known = {}        -- [unit guid or name] = true (up) / false (missing)
local alerted = {}      -- [key] = true once the missing message was printed
local updatePending = false

local function IsSecret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

local function IsUnlocked()
	return ns.IsUnlocked ~= nil and ns.IsUnlocked()
end

local function GetSpellDisplay(spellID)
	local info = C_Spell.GetSpellInfo(spellID)
	if info then
		return info.name, info.iconID
	end
	return "Spell " .. spellID, UNKNOWN_ICON
end

---------------------------------------------------------------------------
-- Checking
---------------------------------------------------------------------------

local function InCombat()
	local inCombat = UnitAffectingCombat("player")
	return IsSecret(inCombat) or inCombat
end

-- true: any tracked spell is up on the unit. false: none. nil: can't tell (secret).
local function CheckUnit(unit)
	for _, spellID in ipairs(TrackPartyBuff.db.spells) do
		if C_Secrets and C_Secrets.ShouldSpellAuraBeSecret then
			local secret = C_Secrets.ShouldSpellAuraBeSecret(spellID)
			if IsSecret(secret) or secret then
				return nil
			end
		end
		if C_UnitAuras.GetUnitAuraBySpellID and C_UnitAuras.GetUnitAuraBySpellID(unit, spellID) then
			return true
		end
		local info = C_Spell.GetSpellInfo(spellID)
		if info and info.name and not IsSecret(info.name)
			and C_UnitAuras.GetAuraDataBySpellName(unit, info.name, "HELPFUL") then
			return true
		end
	end
	return false
end

-- The party members with the tank role: { { unit =, name =, key = }, ... }
local function GetTanks()
	local tanks = {}
	for _, unit in ipairs(PARTY_UNITS) do
		if UnitExists(unit) and UnitGroupRolesAssigned(unit) == "TANK" then
			local name = UnitName(unit)
			if IsSecret(name) then
				name = unit
			end
			table.insert(tanks, { unit = unit, name = name or unit, key = UnitGUID(unit) or unit })
		end
	end
	return tanks
end

---------------------------------------------------------------------------
-- Building and updating
---------------------------------------------------------------------------

local function PlaceHandle()
	local position = TrackPartyBuff.db.position or DEFAULT_POSITION
	handle:ClearAllPoints()
	handle:SetPoint("CENTER", UIParent, "CENTER", position[1], position[2])
end

local function Build()
	handle = CreateFrame("Frame", nil, UIParent)
	handle:SetFrameStrata("MEDIUM")
	handle:SetClampedToScreen(true)
	handle:SetMovable(true)
	handle:RegisterForDrag("LeftButton")
	handle:SetScript("OnDragStart", function(self)
		if IsUnlocked() then
			self:StartMoving()
			self.moving = true
		end
	end)
	handle:SetScript("OnDragStop", function(self)
		if not self.moving then
			return
		end
		self.moving = false
		self:StopMovingOrSizing()
		ns.MoverDropped("trackpartybuff") -- snaps and saves
	end)
	handle.Background = handle:CreateTexture(nil, "BACKGROUND")
	handle.Background:SetAllPoints()
	handle.Background:SetColorTexture(0.3, 1, 0.4, 0.25)
	handle.Label = handle:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	handle.Label:SetPoint("BOTTOM", handle, "TOP", 0, 2)
	handle.Label:SetText("Party tank buff")
end

-- An icon with a border (green: up, red: missing), the tank's name below, blinking
-- while missing. Never takes the mouse.
local function CreateCell()
	local cell = CreateFrame("Frame", nil, handle)
	cell:EnableMouse(false)
	cell.Border = cell:CreateTexture(nil, "BACKGROUND")
	cell.Border:SetAllPoints()
	cell.Texture = cell:CreateTexture(nil, "ARTWORK")
	cell.Texture:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
	cell.Name = cell:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	cell.Name:SetPoint("TOP", cell, "BOTTOM", 0, -2)

	cell.Blink = cell:CreateAnimationGroup()
	cell.Blink:SetLooping("BOUNCE")
	local fade = cell.Blink:CreateAnimation("Alpha")
	fade:SetFromAlpha(1)
	fade:SetToAlpha(0.3)
	fade:SetDuration(0.5)

	cell:Hide()
	return cell
end

local function GetCell(index)
	if not cells[index] then
		cells[index] = CreateCell()
	end
	return cells[index]
end

local function ShowCell(cell, index, count, name, up, blink)
	local db = TrackPartyBuff.db
	cell:SetSize(db.size, db.size)
	local inset = PixelUtil.GetNearestPixelSize(2, cell:GetEffectiveScale(), 1)
	cell.Texture:ClearAllPoints()
	cell.Texture:SetPoint("TOPLEFT", inset, -inset)
	cell.Texture:SetPoint("BOTTOMRIGHT", -inset, inset)

	local _, texture = GetSpellDisplay(db.spells[1] or 0)
	cell.Texture:SetTexture(texture)
	cell.Texture:SetDesaturated(not up)
	if up then
		cell.Border:SetColorTexture(0.2, 0.8, 0.3, 1)
	else
		cell.Border:SetColorTexture(1, 0.15, 0.1, 1)
	end
	cell.Name:SetText(name)

	local step = db.size + db.spacing
	local offset = (index - 1) * step - (count - 1) * step / 2
	cell:ClearAllPoints()
	cell:SetPoint("CENTER", handle, "CENTER", offset, 0)
	cell:Show()
	if blink then
		if not cell.Blink:IsPlaying() then
			cell.Blink:Play()
		end
	else
		cell.Blink:Stop()
		cell:SetAlpha(1)
	end
end

local function Update()
	updatePending = false
	if not handle then
		return
	end
	local db = TrackPartyBuff.db
	local preview = IsUnlocked()
	local count = 0

	if (db.enabled or preview) and #db.spells > 0 then
		local tanks = GetTanks()
		if preview and #tanks == 0 then
			tanks = { { name = "Tank", key = "sample", sample = true } }
		end
		local checkNow = not InCombat()
		local current = {}
		for index, tank in ipairs(tanks) do
			current[tank.key] = true
			if not tank.sample and checkNow then
				local state = CheckUnit(tank.unit)
				if state ~= nil then
					known[tank.key] = state
				end
			end
			local up = tank.sample or known[tank.key] ~= false
			if known[tank.key] == false and db.alert and not alerted[tank.key] and not tank.sample then
				alerted[tank.key] = true
				ns:Print(tank.name .. " is missing the tracked buff.")
			elseif up then
				alerted[tank.key] = nil
			end
			ShowCell(GetCell(index), index, #tanks, tank.name, up, not up and db.alert)
			count = index
		end
		for key in pairs(known) do
			if not current[key] then
				known[key] = nil
				alerted[key] = nil
			end
		end
	end

	for index = count + 1, #cells do
		cells[index].Blink:Stop()
		cells[index]:SetAlpha(1)
		cells[index]:Hide()
	end
end

local function ScheduleUpdate()
	if updatePending or not handle then
		return
	end
	updatePending = true
	C_Timer.After(0, Update)
end

function TrackPartyBuff:Apply()
	if not handle then
		Build()
	end
	local db = self.db
	handle:SetSize(db.size, db.size)
	PlaceHandle()
	local unlocked = IsUnlocked()
	handle:SetShown(db.enabled or unlocked)
	handle:EnableMouse(unlocked)
	handle.Background:SetShown(unlocked)
	handle.Label:SetShown(unlocked)
	Update()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

function TrackPartyBuff:OnLogin()
	self:Apply()
end

-- The unit can be secret while auras are restricted: then just check (it's cheap).
function TrackPartyBuff:OnUnitAura(event, unit)
	if IsSecret(unit) or (type(unit) == "string" and unit:find("^party")) then
		ScheduleUpdate()
	end
end

function TrackPartyBuff:OnStateChanged()
	ScheduleUpdate()
end

function TrackPartyBuff:OnUnlockChanged()
	self:Apply()
end

TrackPartyBuff:RegisterEvent("UNIT_AURA", "OnUnitAura")
TrackPartyBuff:RegisterEvent("PLAYER_ENTERING_WORLD", "OnStateChanged")
TrackPartyBuff:RegisterEvent("GROUP_ROSTER_UPDATE", "OnStateChanged")
TrackPartyBuff:RegisterEvent("PLAYER_ROLES_ASSIGNED", "OnStateChanged")
TrackPartyBuff:RegisterEvent("PLAYER_REGEN_ENABLED", "OnStateChanged") -- restrictions lift: check again
TrackPartyBuff:RegisterEvent("PLAYER_REGEN_DISABLED", "OnStateChanged")

if ns.RegisterMover then
	ns:RegisterMover("trackpartybuff", {
		title = "Party tank buff",
		getFrame = function()
			if TrackPartyBuff.db and TrackPartyBuff.db.enabled then
				return handle
			end
		end,
		save = function(x, y)
			TrackPartyBuff.db.position = { x, y }
			if handle then
				PlaceHandle()
			end
		end,
	})
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------

-- Adds one buff by spell ID or by the name of a spell the client knows. Several can be
-- typed at once, separated by commas. Returns an error message, or nil when all were added.
function TrackPartyBuff:AddSpell(input)
	input = strtrim(input or "")
	if input == "" then
		return "Type a spell ID or name."
	end
	local errors = {}
	for part in input:gmatch("[^,]+") do
		part = strtrim(part)
		local spellID = tonumber(part)
		local info = C_Spell.GetSpellInfo(spellID or part)
		if info then
			spellID = info.spellID
		end
		local listed = false
		for _, id in ipairs(self.db.spells) do
			if id == spellID then
				listed = true
			end
		end
		if not spellID then
			table.insert(errors, "No spell called \"" .. part .. "\" found. Try its spell ID.")
		elseif listed then
			table.insert(errors, "That one is already on the list.")
		else
			table.insert(self.db.spells, spellID)
		end
	end
	known = {}
	alerted = {}
	self:Apply()
	self:UpdateList()
	return errors[1]
end

function TrackPartyBuff:RemoveSpell(spellID)
	for index, listed in ipairs(self.db.spells) do
		if listed == spellID then
			table.remove(self.db.spells, index)
			break
		end
	end
	known = {}
	alerted = {}
	self:Apply()
	self:UpdateList()
end

function TrackPartyBuff:UpdateList()
	if not self.listBox then
		return
	end
	local entries = {}
	for _, spellID in ipairs(self.db.spells) do
		local name, icon = GetSpellDisplay(spellID)
		table.insert(entries, { spellID = spellID, name = name, icon = icon })
	end
	self.listBox:SetDataProvider(CreateDataProvider(entries), ScrollBoxConstants.RetainScrollPosition)
	self.emptyText:SetShown(#entries == 0)
end

local function InitializeListRow(row, entry)
	if not row.Icon then
		row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		row:RegisterForClicks("LeftButtonUp")

		row.Icon = row:CreateTexture(nil, "ARTWORK")
		row.Icon:SetSize(ROW_HEIGHT - 4, ROW_HEIGHT - 4)
		row.Icon:SetPoint("LEFT", 2, 0)
		row.Icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)

		row.Name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.Name:SetPoint("LEFT", row.Icon, "RIGHT", 6, 0)
		row.Name:SetPoint("RIGHT", -4, 0)
		row.Name:SetJustifyH("LEFT")
		row.Name:SetWordWrap(false)

		row:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetSpellByID(self.spellID)
			GameTooltip:AddLine("Click to remove it from the list", 0.6, 0.8, 1)
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function()
			GameTooltip:Hide()
		end)
		row:SetScript("OnClick", function(self)
			GameTooltip:Hide()
			TrackPartyBuff:RemoveSpell(self.spellID)
		end)
	end

	row.spellID = entry.spellID
	row.Icon:SetTexture(entry.icon)
	row.Name:SetText(entry.name .. "  |cff808080" .. entry.spellID .. "|r")
end

---------------------------------------------------------------------------
-- Page
---------------------------------------------------------------------------

local function CreateLabel(parent, text, template)
	local label = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
	label:SetJustifyH("LEFT")
	label:SetText(text)
	return label
end

local function CreateCheck(parent, text, checked, onClick)
	local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	check.Text:SetFontObject("GameFontHighlight")
	check.Text:SetText(text)
	check:SetChecked(checked)
	check:SetScript("OnClick", function(button)
		onClick(button:GetChecked())
	end)
	return check
end

function TrackPartyBuff:CreatePage(page)
	local module = self

	local title = CreateLabel(page, "Track Party Buff", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 4, -4)
	local intro = CreateLabel(page, "Shows whether the tanks in your party (members with the tank role) have a buff, "
		.. "like Thorns, and alerts when it falls off. Add one spell or several (any of them counts) by spell ID or "
		.. "name; separate several with commas. Tanks are only checked outside combat. Nothing shows without a tank. "
		.. "Move it with |cffffd100Unlock frames|r or on the Layout page.", "GameFontDisableSmall")
	intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	intro:SetPoint("RIGHT", page, "RIGHT", -4, 0)

	local enableCheck = CreateCheck(page, "Track the buff on party tanks", self.db.enabled, function(checked)
		module.db.enabled = checked
		module:Apply()
	end)
	enableCheck:SetPoint("TOPLEFT", intro, "BOTTOMLEFT", -4, -6)

	local alertCheck = CreateCheck(page, "Alert (blink and chat message) when it is missing", self.db.alert, function(checked)
		module.db.alert = checked
		module:Apply()
	end)
	alertCheck:SetPoint("TOPLEFT", enableCheck, "BOTTOMLEFT", 0, 0)

	local addLabel = CreateLabel(page, "Spell ID or name")
	addLabel:SetPoint("TOPLEFT", alertCheck, "BOTTOMLEFT", 4, -10)
	local addBox = CreateFrame("EditBox", nil, page, "InputBoxTemplate")
	addBox:SetSize(150, 20)
	addBox:SetPoint("LEFT", addLabel, "RIGHT", 12, 0)
	addBox:SetAutoFocus(false)
	local addButton = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
	addButton:SetSize(70, 22)
	addButton:SetPoint("LEFT", addBox, "RIGHT", 8, 0)
	addButton:SetText("Add")
	local addError = CreateLabel(page, "", "GameFontRedSmall")
	addError:SetPoint("TOPLEFT", addLabel, "BOTTOMLEFT", 0, -6)

	local function Add()
		local message = module:AddSpell(addBox:GetText())
		addError:SetText(message or "")
		if not message then
			addBox:SetText("")
		end
		addBox:ClearFocus()
	end
	addButton:SetScript("OnClick", Add)
	addBox:SetScript("OnEnterPressed", Add)
	addBox:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)

	local listBox = CreateFrame("Frame", nil, page, "WowScrollBoxList")
	listBox:SetPoint("TOPLEFT", addLabel, "BOTTOMLEFT", 0, -22)
	listBox:SetPoint("RIGHT", page, "RIGHT", -16, 0)
	listBox:SetHeight(ROW_HEIGHT * 5)
	local listBar = CreateFrame("EventFrame", nil, page, "MinimalScrollBar")
	listBar:SetPoint("TOPLEFT", listBox, "TOPRIGHT", 4, 0)
	listBar:SetPoint("BOTTOMLEFT", listBox, "BOTTOMRIGHT", 4, 0)
	local view = CreateScrollBoxListLinearView()
	view:SetElementExtent(ROW_HEIGHT)
	view:SetElementInitializer("Button", InitializeListRow)
	ScrollUtil.InitScrollBoxListWithScrollBar(listBox, listBar, view)
	self.listBox = listBox
	self.emptyText = CreateLabel(page, "No buff tracked yet.", "GameFontDisable")
	self.emptyText:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)

	local sizeLabel = CreateLabel(page, "Icon size")
	sizeLabel:SetPoint("TOPLEFT", listBox, "BOTTOMLEFT", 0, -16)
	sizeLabel:SetWidth(120)
	local slider = CreateFrame("Frame", nil, page, "MinimalSliderWithSteppersTemplate")
	slider:SetPoint("LEFT", sizeLabel, "RIGHT", 8, 0)
	slider:SetSize(200, 20)
	slider:Init(self.db.size, 16, 80, 64, {
		[MinimalSliderWithSteppersMixin.Label.Right] = function(value)
			return string.format("%d", value)
		end,
	})
	slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
		value = math.floor(value + 0.5)
		if module.db.size ~= value then
			module.db.size = value
			module:Apply()
		end
	end, slider)
	ns.MakeSliderEditable(slider)

	self:UpdateList()
end

function TrackPartyBuff:OnPageShown(page)
	self:UpdateList()
end
