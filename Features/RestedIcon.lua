local addonName, ns = ...

-- Rested icon: the small "Zzz" badge that shows while you are in a rested area (inn or
-- capital city), so you see at a glance that you are resting.
--
-- Until you move it, it sits on the top-right corner of the player frame (the PvP flag
-- icon uses the top-left corner). Unlock frames (or the Layout page) moves it anywhere;
-- the position is then saved as an offset from the screen centre, like the other movable
-- frames. While unlocked it is always shown, with a blue background, so it can be found
-- and dragged.

local RestedIcon = ns:RegisterModule("RestedIcon", {
	title = "Rested Icon",
	order = 29,
	defaults = {
		enabled = true,
		size = 24,
		position = nil, -- { x, y } icon centre from the screen centre; nil = on the player frame
	},
})

local PLAYER_FRAME = "AdamAddonPlayerFrame" -- built by UnitFrames
local FALLBACK_POSITION = { -200, -150 }    -- when the player frame doesn't exist

local TEXTURE = "Interface\\CharacterFrame\\UI-StateIcon"
local TEXCOORD = { 0, 0.5, 0, 0.421875 } -- the "Zzz" cell of the sheet

local icon
local isTest = false

local function IsUnlocked()
	return ns.IsUnlocked ~= nil and ns.IsUnlocked()
end

local function IsSecret(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

local function IsRested()
	local resting = IsResting()
	if IsSecret(resting) then
		return false
	end
	return resting and true or false
end

---------------------------------------------------------------------------
-- The icon
---------------------------------------------------------------------------

local function Build()
	icon = CreateFrame("Frame", "AdamAddonRestedIconFrame", UIParent)
	icon:SetFrameStrata("MEDIUM")
	icon:SetClampedToScreen(true)
	icon:SetMovable(true)
	icon:RegisterForDrag("LeftButton")
	icon:SetScript("OnDragStart", function(self)
		if IsUnlocked() then
			self:StartMoving()
			self.moving = true
		end
	end)
	icon:SetScript("OnDragStop", function(self)
		if not self.moving then
			return
		end
		self.moving = false
		self:StopMovingOrSizing()
		ns.MoverDropped("restedicon") -- snaps and saves
	end)

	icon.Background = icon:CreateTexture(nil, "BACKGROUND")
	icon.Background:SetAllPoints()
	icon.Background:SetColorTexture(0.2, 0.6, 1, 0.25)

	icon.Texture = icon:CreateTexture(nil, "ARTWORK")
	icon.Texture:SetAllPoints()
	icon.Texture:SetTexture(TEXTURE)
	icon.Texture:SetTexCoord(unpack(TEXCOORD))

	icon.Label = icon:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	icon.Label:SetPoint("BOTTOM", icon, "TOP", 0, 2)
	icon.Label:SetText("Rested")
end

local function PlaceIcon()
	icon:ClearAllPoints()
	local position = RestedIcon.db.position
	if position then
		icon:SetPoint("CENTER", UIParent, "CENTER", position[1], position[2])
		return
	end
	local playerFrame = _G[PLAYER_FRAME]
	if playerFrame then
		icon:SetPoint("CENTER", playerFrame, "TOPRIGHT", 0, 0)
	else
		icon:SetPoint("CENTER", UIParent, "CENTER", FALLBACK_POSITION[1], FALLBACK_POSITION[2])
	end
end

function RestedIcon:Refresh()
	if not icon then
		return
	end
	local db = self.db
	local unlocked = IsUnlocked()
	icon:SetSize(db.size, db.size)
	PlaceIcon()
	icon:EnableMouse(unlocked)
	icon.Background:SetShown(unlocked)
	icon.Label:SetShown(unlocked)
	icon:SetShown(db.enabled and (unlocked or isTest or IsRested()))
end

function RestedIcon:SetTest(test)
	isTest = test
	self:Refresh()
end

function RestedIcon:ResetPosition()
	self.db.position = nil
	self:Refresh()
end

if ns.RegisterMover then
	ns:RegisterMover("restedicon", {
		title = "Rested icon",
		getFrame = function()
			if RestedIcon.db and RestedIcon.db.enabled then
				return icon
			end
		end,
		save = function(x, y)
			RestedIcon.db.position = { x, y }
			if icon then
				PlaceIcon()
			end
		end,
	})
end

function RestedIcon:OnLogin()
	Build()
	self:Refresh()
end

-- The Unlock frames checkbox: the icon is shown and takes the mouse.
function RestedIcon:OnUnlockChanged()
	self:Refresh()
end

function RestedIcon:OnRestingChanged()
	self:Refresh()
end

-- PLAYER_UPDATE_RESTING fires when you enter or leave a rested area; the other two
-- cover logging in and zoning, when the state is already set before any change event.
RestedIcon:RegisterEvent("PLAYER_UPDATE_RESTING", "OnRestingChanged")
RestedIcon:RegisterEvent("PLAYER_ENTERING_WORLD", "OnRestingChanged")
RestedIcon:RegisterEvent("ZONE_CHANGED_NEW_AREA", "OnRestingChanged")

---------------------------------------------------------------------------
-- Page
---------------------------------------------------------------------------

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

function RestedIcon:CreatePage(page)
	local module = self

	local title = page:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 4, -4)
	title:SetText("Rested Icon")

	local help = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	help:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
	help:SetPoint("RIGHT", page, "RIGHT", -4, 0)
	help:SetJustifyH("LEFT")
	help:SetText("Shows an icon while you are in a rested area (inn or capital city). It starts on the "
		.. "top-right corner of the player frame. To move it, tick Unlock frames in the window's "
		.. "title bar and drag it (or set X/Y on the Layout page).")

	local enableCheck = CreateCheck(page, "Show the icon when rested", self.db.enabled, function(checked)
		module.db.enabled = checked
		module:Refresh()
	end)
	enableCheck:SetPoint("TOPLEFT", help, "BOTTOMLEFT", -4, -10)
	self.enableCheck = enableCheck

	local testCheck = CreateCheck(page, "Preview (show it even when not rested)", isTest, function(checked)
		module:SetTest(checked)
	end)
	testCheck:SetPoint("TOPLEFT", enableCheck, "BOTTOMLEFT", 0, 2)

	local reset = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
	reset:SetPoint("TOPLEFT", testCheck, "BOTTOMLEFT", 4, -10)
	reset:SetSize(140, 22)
	reset:SetText("Reset position")
	reset:SetScript("OnClick", function()
		module:ResetPosition()
	end)
end

function RestedIcon:OnPageShown(page)
	self.enableCheck:SetChecked(self.db.enabled)
end
