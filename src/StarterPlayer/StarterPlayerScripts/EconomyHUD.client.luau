--!strict
-- src/StarterPlayer/StarterPlayerScripts/EconomyHUD.client.luau
-- Milestone 0.5.5: Unified Minimalist HUD, 1-8 Quick-Access Bar, Contextual Mini-Pill, Compartment Bag, and Workshop Modal.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local EconomyCatalog = require(ReplicatedStorage.Shared.EconomyCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)
local ClientState = require(StarterPlayer.StarterPlayerScripts.Client.ClientState)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local GetEconomySnapshotRF = Remotes:WaitForChild("GetEconomySnapshot") :: RemoteFunction
local ProcessRecipeRF = Remotes:WaitForChild("ProcessRecipe") :: RemoteFunction
local EquipToolRF = Remotes:WaitForChild("EquipTool") :: RemoteFunction
local DeleteBlueprintRF = Remotes:WaitForChild("DeleteBlueprint") :: RemoteFunction
local RecallUnitRF = Remotes:WaitForChild("RecallUnit") :: RemoteFunction
local TransferUnitCargoRF = Remotes:WaitForChild("TransferUnitCargo") :: RemoteFunction

local EconomyUpdatedRE = Remotes:WaitForChild("EconomyUpdated") :: RemoteEvent
local ToastNotificationRE = Remotes:WaitForChild("ToastNotification") :: RemoteEvent
local OpenWorkshopUIRE = Remotes:WaitForChild("OpenWorkshopUI") :: RemoteEvent

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

-- Theme
local C_BG = Color3.fromRGB(18, 22, 30)
local C_SURFACE = Color3.fromRGB(28, 33, 44)
local C_CARD = Color3.fromRGB(38, 44, 58)
local C_BTN = Color3.fromRGB(50, 58, 76)
local C_ACCENT = Color3.fromRGB(66, 158, 255)
local C_GREEN = Color3.fromRGB(52, 190, 114)
local C_GOLD = Color3.fromRGB(234, 184, 52)
local C_CYAN = Color3.fromRGB(54, 198, 214)
local C_DANGER = Color3.fromRGB(186, 62, 62)
local C_TEXT = Color3.fromRGB(238, 242, 248)
local C_MUTED = Color3.fromRGB(160, 170, 186)
local C_BORDER = Color3.fromRGB(68, 78, 98)

local ALL_MATERIALS: { Types.MaterialId } = {
	"WoodLog" :: Types.MaterialId,
	"WoodPlank" :: Types.MaterialId,
	"Stone" :: Types.MaterialId,
	"StoneBlock" :: Types.MaterialId,
	"ClayBrick" :: Types.MaterialId,
	"IronOre" :: Types.MaterialId,
	"Coal" :: Types.MaterialId,
	"IronIngot" :: Types.MaterialId,
}

local BAG_TABS: { ClientState.BagTab } = {
	"Resources" :: ClientState.BagTab,
	"Tools" :: ClientState.BagTab,
	"Blocks" :: ClientState.BagTab,
	"Blueprints" :: ClientState.BagTab,
	"Units" :: ClientState.BagTab,
}

local DIGIT_KEYS: { Enum.KeyCode } = {
	Enum.KeyCode.One,
	Enum.KeyCode.Two,
	Enum.KeyCode.Three,
	Enum.KeyCode.Four,
	Enum.KeyCode.Five,
	Enum.KeyCode.Six,
	Enum.KeyCode.Seven,
	Enum.KeyCode.Eight,
}

local SHORT_BLOCKS: { [Types.ComponentId]: string } = {
	Foundation = "Found",
	Wall = "Wall",
	Floor = "Floor",
	Beam = "Beam",
	Roof = "Roof",
	UnitCore = "Core",
	Wheel = "Wheel",
	CargoCrate = "Crate",
}

local SHORT_TOOLS: { [Types.ToolId]: string } = {
	BareHands = "Hands",
	StoneAxe = "St.Axe",
	StonePickaxe = "St.Pick",
	IronAxe = "Ir.Axe",
	IronPickaxe = "Ir.Pick",
}

-- Per-block chosen material inside Blocks tab
local chosenBlockMat: { [Types.ComponentId]: Types.MaterialId } = {}
for i = 1, #BuildCatalog.ComponentOrder do
	local cid: Types.ComponentId = BuildCatalog.ComponentOrder[i]
	local def = ComponentCatalog.Get(cid)
	chosenBlockMat[cid] = def.DefaultMaterial
end

local pendingPinItem: ClientState.QuickSlotItem? = nil
local isWorkshopOpen = false
local toastSeq = 0

-- UI Builders
local function round(obj: GuiObject, px: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, px)
	c.Parent = obj
end

local function stroke(obj: GuiObject, col: Color3, thick: number): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = col
	s.Thickness = thick
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = obj
	return s
end

local function makeFrame(parent: Instance, name: string, size: UDim2, pos: UDim2, bg: Color3, radius: number?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = size
	f.Position = pos
	f.BackgroundColor3 = bg
	f.BorderSizePixel = 0
	f.ClipsDescendants = true
	f.Parent = parent
	if radius ~= nil and radius > 0 then
		round(f, radius)
	end
	return f
end

local function makeLabel(
	parent: Instance,
	text: string,
	size: UDim2,
	pos: UDim2,
	font: Enum.Font,
	textSize: number,
	color: Color3,
	xAlign: Enum.TextXAlignment?
): TextLabel
	local l = Instance.new("TextLabel")
	l.Size = size
	l.Position = pos
	l.BackgroundTransparency = 1
	l.Text = text
	l.Font = font
	l.TextSize = textSize
	l.TextColor3 = color
	l.TextXAlignment = if xAlign ~= nil then xAlign else Enum.TextXAlignment.Left
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.Parent = parent
	return l
end

local function makeBtn(
	parent: Instance,
	text: string,
	size: UDim2,
	pos: UDim2,
	bg: Color3,
	textColor: Color3,
	textSize: number,
	radius: number?
): TextButton
	local b = Instance.new("TextButton")
	b.Size = size
	b.Position = pos
	b.BackgroundColor3 = bg
	b.TextColor3 = textColor
	b.Font = Enum.Font.GothamBold
	b.TextSize = textSize
	b.Text = text
	b.BorderSizePixel = 0
	b.AutoButtonColor = true
	b.ClipsDescendants = true
	b.Parent = parent
	if radius ~= nil and radius > 0 then
		round(b, radius)
	end
	return b
end

local function clearChildren(container: Instance)
	local list = container:GetChildren()
	for i = 1, #list do
		if list[i]:IsA("GuiObject") then
			list[i]:Destroy()
		end
	end
end

-- Domain Lookups
local function matColor(matId: Types.MaterialId): Color3
	return MaterialCatalog.Get(matId).Color
end

local function matName(matId: Types.MaterialId): string
	return MaterialCatalog.Get(matId).DisplayName
end

local function matWeight(matId: Types.MaterialId): number
	return MaterialCatalog.Get(matId).Density
end

local function invCount(matId: Types.MaterialId): number
	local eco = ClientState.Economy
	if eco == nil then
		return 0
	end
	return eco.Inventory[matId] or 0
end

local function hasTool(toolId: Types.ToolId): boolean
	if toolId == "BareHands" then
		return true
	end
	local eco = ClientState.Economy
	if eco == nil then
		return false
	end
	return eco.OwnedTools[toolId] == true
end

local function blueprintCostSummary(bp: Types.BlueprintData): string
	local totals: { [Types.MaterialId]: number } = {}
	for i = 1, #bp.Parts do
		local p = bp.Parts[i]
		local cost = BuildCatalog.GetBuildCost(p.ComponentId, p.MaterialId)
		if cost ~= nil then
			for m = 1, #ALL_MATERIALS do
				local mid: Types.MaterialId = ALL_MATERIALS[m]
				local qty = cost[mid]
				if qty ~= nil and qty > 0 then
					totals[mid] = (totals[mid] or 0) + qty
				end
			end
		end
	end
	local parts: { string } = {}
	for m = 1, #ALL_MATERIALS do
		local mid: Types.MaterialId = ALL_MATERIALS[m]
		local qty = totals[mid]
		if qty ~= nil and qty > 0 then
			table.insert(parts, string.format("%s x%d", matName(mid), qty))
		end
	end
	return if #parts > 0 then table.concat(parts, ", ") else "Free"
end

-- Root ScreenGui
local oldHud = playerGui:FindFirstChild("WarEverHUD")
if oldHud ~= nil then
	oldHud:Destroy()
end

local hud = Instance.new("ScreenGui")
hud.Name = "WarEverHUD"
hud.ResetOnSpawn = false
hud.IgnoreGuiInset = false
hud.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
hud.Parent = playerGui

--------------------------------------------------------------------------------
-- 1. TOP-RIGHT WEIGHT PILL (140x28)
--------------------------------------------------------------------------------
local weightPill = makeBtn(hud, "", UDim2.new(0, 140, 0, 28), UDim2.new(1, -14, 0, 10), C_BG, C_TEXT, 12, 7)
weightPill.Name = "WeightPill"
weightPill.AnchorPoint = Vector2.new(1, 0)
weightPill.BackgroundTransparency = 0.08
stroke(weightPill, C_BORDER, 1)

local weightText = makeLabel(
	weightPill,
	"0/1000 kg",
	UDim2.new(1, -10, 1, -4),
	UDim2.new(0, 5, 0, 0),
	Enum.Font.GothamBold,
	12,
	C_TEXT,
	Enum.TextXAlignment.Center
)

local weightBg = makeFrame(weightPill, "BarBg", UDim2.new(1, 0, 0, 3), UDim2.new(0, 0, 1, -3), C_SURFACE, 0)
local weightFill = makeFrame(weightBg, "BarFill", UDim2.new(0, 0, 1, 0), UDim2.new(0, 0, 0, 0), C_GREEN, 0)

weightPill.MouseButton1Click:Connect(function()
	ClientState.SetBagOpen(true, "Resources")
end)

--------------------------------------------------------------------------------
-- 2. CENTER-TOP TOAST BANNER
--------------------------------------------------------------------------------
local toastBox = makeFrame(hud, "ToastBanner", UDim2.new(0, 360, 0, 30), UDim2.new(0.5, 0, 0, 12), C_BG, 7)
toastBox.AnchorPoint = Vector2.new(0.5, 0)
toastBox.BackgroundTransparency = 0.08
toastBox.Visible = false
local toastStroke = stroke(toastBox, C_GREEN, 1.5)
local toastText = makeLabel(
	toastBox,
	"",
	UDim2.new(1, -16, 1, 0),
	UDim2.new(0, 8, 0, 0),
	Enum.Font.GothamMedium,
	12,
	C_TEXT,
	Enum.TextXAlignment.Center
)

local function showToastBanner(msg: string, isError: boolean)
	toastSeq += 1
	local seq = toastSeq
	toastBox.Visible = true
	toastBox.BackgroundTransparency = 0.08
	toastText.TextTransparency = 0
	toastText.Text = msg
	toastStroke.Color = if isError then C_DANGER else C_GREEN
	toastText.TextColor3 = if isError then Color3.fromRGB(255, 165, 165) else Color3.fromRGB(185, 250, 210)

	task.delay(2.4, function()
		if toastSeq ~= seq then
			return
		end
		local t1 = TweenService:Create(toastBox, TweenInfo.new(0.35), { BackgroundTransparency = 1 })
		local t2 = TweenService:Create(toastText, TweenInfo.new(0.35), { TextTransparency = 1 })
		t1:Play()
		t2:Play()
		t1.Completed:Connect(function()
			if toastSeq == seq then
				toastBox.Visible = false
			end
		end)
	end)
end

--------------------------------------------------------------------------------
-- 3. CONTEXTUAL MINI-PILL (Docked above hotbar at Y = -66)
--------------------------------------------------------------------------------
local miniPill = makeFrame(hud, "ContextMiniPill", UDim2.new(0, 620, 0, 32), UDim2.new(0.5, 0, 1, -66), C_BG, 8)
miniPill.AnchorPoint = Vector2.new(0.5, 1)
miniPill.BackgroundTransparency = 0.08
miniPill.Visible = false
stroke(miniPill, C_BORDER, 1)

local miniConstraint = Instance.new("UISizeConstraint")
miniConstraint.MaxSize = Vector2.new(620, 32)
miniConstraint.Parent = miniPill

local miniPad = Instance.new("UIPadding")
miniPad.PaddingLeft = UDim.new(0, 6)
miniPad.PaddingRight = UDim.new(0, 6)
miniPad.Parent = miniPill

local miniList = Instance.new("UIListLayout")
miniList.FillDirection = Enum.FillDirection.Horizontal
miniList.HorizontalAlignment = Enum.HorizontalAlignment.Center
miniList.VerticalAlignment = Enum.VerticalAlignment.Center
miniList.SortOrder = Enum.SortOrder.LayoutOrder
miniList.Padding = UDim.new(0, 4)
miniList.Parent = miniPill

--------------------------------------------------------------------------------
-- 4. BOTTOM-CENTER 1-8 QUICK-ACCESS BAR + [I] BAG
--------------------------------------------------------------------------------
local hotbar = makeFrame(hud, "QuickHotbar", UDim2.new(0, 470, 0, 52), UDim2.new(0.5, 0, 1, -12), C_BG, 9)
hotbar.AnchorPoint = Vector2.new(0.5, 1)
hotbar.BackgroundTransparency = 0.1
stroke(hotbar, C_BORDER, 1)

local hotbarPad = Instance.new("UIPadding")
hotbarPad.PaddingLeft = UDim.new(0, 6)
hotbarPad.PaddingRight = UDim.new(0, 6)
hotbarPad.Parent = hotbar

local hotbarLayout = Instance.new("UIListLayout")
hotbarLayout.FillDirection = Enum.FillDirection.Horizontal
hotbarLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
hotbarLayout.VerticalAlignment = Enum.VerticalAlignment.Center
hotbarLayout.SortOrder = Enum.SortOrder.LayoutOrder
hotbarLayout.Padding = UDim.new(0, 4)
hotbarLayout.Parent = hotbar

local slotButtons: { [number]: TextButton } = {}
local slotStrokes: { [number]: UIStroke } = {}

local function activateSlot(slotIdx: number)
	local item = ClientState.ActivateQuickSlot(slotIdx)
	if item == nil then
		return
	end
	if item.Kind == "Tool" then
		task.spawn(function()
			local ok, res = pcall(function()
				return EquipToolRF:InvokeServer(item.Id)
			end)
			if not ok then
				ClientState.ShowToast("Failed to equip tool.", true)
			elseif typeof(res) == "table" then
				local tbl = res :: { [string]: unknown }
				if tbl["Success"] == false and typeof(tbl["Message"]) == "string" then
					ClientState.ShowToast(tbl["Message"] :: string, true)
				end
			end
		end)
	end
end

for idx = 1, ClientState.MaxQuickSlots do
	local slotBtn = makeBtn(hotbar, "", UDim2.new(0, 46, 0, 46), UDim2.new(0, 0, 0, 0), C_SURFACE, C_TEXT, 11, 6)
	slotBtn.Name = "Slot_" .. tostring(idx)
	slotBtn.LayoutOrder = idx
	local st = stroke(slotBtn, C_BORDER, 1)
	slotButtons[idx] = slotBtn
	slotStrokes[idx] = st

	slotBtn.MouseButton1Click:Connect(function()
		activateSlot(idx)
	end)
end

local bagBtn = makeBtn(hotbar, "[I]\nBag", UDim2.new(0, 56, 0, 46), UDim2.new(0, 0, 0, 0), C_BTN, C_TEXT, 11, 6)
bagBtn.Name = "BagToggleButton"
bagBtn.LayoutOrder = 9
stroke(bagBtn, C_ACCENT, 1.2)
bagBtn.MouseButton1Click:Connect(function()
	ClientState.SetBagOpen(not ClientState.BagOpen, nil)
end)

--------------------------------------------------------------------------------
-- 5. UNIFIED COMPARTMENT BAG MODAL
--------------------------------------------------------------------------------
local bagModal = makeFrame(hud, "CompartmentBag", UDim2.new(0.68, 0, 0.62, 0), UDim2.new(0.5, 0, 0.48, 0), C_BG, 10)
bagModal.AnchorPoint = Vector2.new(0.5, 0.5)
bagModal.BackgroundTransparency = 0.04
bagModal.Visible = false
stroke(bagModal, C_BORDER, 1.5)

local bagConstraint = Instance.new("UISizeConstraint")
bagConstraint.MinSize = Vector2.new(480, 300)
bagConstraint.MaxSize = Vector2.new(660, 420)
bagConstraint.Parent = bagModal

local bagHeader = makeFrame(bagModal, "BagHeader", UDim2.new(1, -16, 0, 34), UDim2.new(0, 8, 0, 8), C_SURFACE, 7)

local tabsHolder = makeFrame(bagHeader, "TabsHolder", UDim2.new(1, -50, 1, 0), UDim2.new(0, 4, 0, 0), C_SURFACE, 0)
tabsHolder.BackgroundTransparency = 1
local tabsLayout = Instance.new("UIListLayout")
tabsLayout.FillDirection = Enum.FillDirection.Horizontal
tabsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
tabsLayout.SortOrder = Enum.SortOrder.LayoutOrder
tabsLayout.Padding = UDim.new(0, 4)
tabsLayout.Parent = tabsHolder

local tabButtons: { [ClientState.BagTab]: TextButton } = {}
for i = 1, #BAG_TABS do
	local tabId: ClientState.BagTab = BAG_TABS[i]
	local tb = makeBtn(tabsHolder, tabId, UDim2.new(0, 86, 0, 26), UDim2.new(0, 0, 0, 0), C_BTN, C_TEXT, 12, 6)
	tb.Name = "Tab_" .. tabId
	tb.LayoutOrder = i
	tabButtons[tabId] = tb
	tb.MouseButton1Click:Connect(function()
		pendingPinItem = nil
		ClientState.SetBagTab(tabId)
	end)
end

local bagCloseBtn = makeBtn(bagHeader, "[X]", UDim2.new(0, 38, 0, 26), UDim2.new(1, -42, 0.5, -13), C_DANGER, C_TEXT, 12, 6)
bagCloseBtn.MouseButton1Click:Connect(function()
	pendingPinItem = nil
	ClientState.SetBagOpen(false, nil)
end)

-- Inline Pin-to-Slot Strip
local pinStrip = makeFrame(bagModal, "PinPickerStrip", UDim2.new(1, -16, 0, 30), UDim2.new(0, 8, 0, 46), C_CARD, 6)
pinStrip.Visible = false
stroke(pinStrip, C_GOLD, 1.2)

local pinLabel = makeLabel(pinStrip, "Pick Slot:", UDim2.new(0, 140, 1, 0), UDim2.new(0, 8, 0, 0), Enum.Font.GothamBold, 11, C_GOLD)

local pinBtnRow = makeFrame(pinStrip, "PinButtons", UDim2.new(1, -210, 1, 0), UDim2.new(0, 150, 0, 0), C_CARD, 0)
pinBtnRow.BackgroundTransparency = 1
local pinBtnLayout = Instance.new("UIListLayout")
pinBtnLayout.FillDirection = Enum.FillDirection.Horizontal
pinBtnLayout.VerticalAlignment = Enum.VerticalAlignment.Center
pinBtnLayout.SortOrder = Enum.SortOrder.LayoutOrder
pinBtnLayout.Padding = UDim.new(0, 4)
pinBtnLayout.Parent = pinBtnRow

for sIdx = 1, ClientState.MaxQuickSlots do
	local pb = makeBtn(pinBtnRow, tostring(sIdx), UDim2.new(0, 26, 0, 22), UDim2.new(0, 0, 0, 0), C_BTN, C_TEXT, 11, 4)
	pb.LayoutOrder = sIdx
	pb.MouseButton1Click:Connect(function()
		if pendingPinItem ~= nil then
			ClientState.SetQuickSlot(sIdx, pendingPinItem)
			ClientState.ShowToast(string.format("Pinned %s to Slot [%d]", pendingPinItem.Label, sIdx), false)
			pendingPinItem = nil
			pinStrip.Visible = false
		end
	end)
end

local pinCancelBtn = makeBtn(pinStrip, "Cancel", UDim2.new(0, 50, 0, 22), UDim2.new(1, -54, 0.5, -11), C_DANGER, C_TEXT, 10, 4)
pinCancelBtn.MouseButton1Click:Connect(function()
	pendingPinItem = nil
	pinStrip.Visible = false
end)

-- Bag Body ScrollingFrame
local bagScroll = Instance.new("ScrollingFrame")
bagScroll.Name = "BagContentScroll"
bagScroll.Size = UDim2.new(1, -16, 1, -58)
bagScroll.Position = UDim2.new(0, 8, 0, 48)
bagScroll.BackgroundColor3 = C_SURFACE
bagScroll.BorderSizePixel = 0
bagScroll.ClipsDescendants = true
bagScroll.ScrollBarThickness = 6
bagScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
bagScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
bagScroll.Parent = bagModal
round(bagScroll, 7)

local bagPad = Instance.new("UIPadding")
bagPad.PaddingTop = UDim.new(0, 6)
bagPad.PaddingBottom = UDim.new(0, 6)
bagPad.PaddingLeft = UDim.new(0, 6)
bagPad.PaddingRight = UDim.new(0, 6)
bagPad.Parent = bagScroll

local bagListLayout = Instance.new("UIListLayout")
bagListLayout.SortOrder = Enum.SortOrder.LayoutOrder
bagListLayout.Padding = UDim.new(0, 6)
bagListLayout.Parent = bagScroll

local function openPinPicker(item: ClientState.QuickSlotItem)
	pendingPinItem = item
	pinLabel.Text = "Pin " .. item.Label .. " ->"
	pinStrip.Visible = true
	bagScroll.Position = UDim2.new(0, 8, 0, 80)
	bagScroll.Size = UDim2.new(1, -16, 1, -88)
end

local function closePinPicker()
	pendingPinItem = nil
	pinStrip.Visible = false
	bagScroll.Position = UDim2.new(0, 8, 0, 48)
	bagScroll.Size = UDim2.new(1, -16, 1, -56)
end

--------------------------------------------------------------------------------
-- 6. WORKSHOP & FORGE MODAL
--------------------------------------------------------------------------------
local workshopModal = makeFrame(hud, "WorkshopModal", UDim2.new(0, 460, 0, 360), UDim2.new(0.5, 0, 0.5, 0), C_BG, 10)
workshopModal.AnchorPoint = Vector2.new(0.5, 0.5)
workshopModal.Visible = false
stroke(workshopModal, C_GOLD, 1.5)

local wsHeader = makeFrame(workshopModal, "Header", UDim2.new(1, -16, 0, 32), UDim2.new(0, 8, 0, 8), C_SURFACE, 6)
makeLabel(wsHeader, "Workshop & Forge", UDim2.new(1, -50, 1, 0), UDim2.new(0, 10, 0, 0), Enum.Font.GothamBold, 14, C_GOLD)
local wsCloseBtn = makeBtn(wsHeader, "[X]", UDim2.new(0, 38, 0, 24), UDim2.new(1, -42, 0.5, -12), C_DANGER, C_TEXT, 11, 5)
wsCloseBtn.MouseButton1Click:Connect(function()
	isWorkshopOpen = false
	workshopModal.Visible = false
end)

local wsScroll = Instance.new("ScrollingFrame")
wsScroll.Name = "RecipeScroll"
wsScroll.Size = UDim2.new(1, -16, 1, -54)
wsScroll.Position = UDim2.new(0, 8, 0, 46)
wsScroll.BackgroundColor3 = C_SURFACE
wsScroll.BorderSizePixel = 0
wsScroll.ClipsDescendants = true
wsScroll.ScrollBarThickness = 5
wsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
wsScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
wsScroll.Parent = workshopModal
round(wsScroll, 6)

local wsPad = Instance.new("UIPadding")
wsPad.PaddingTop = UDim.new(0, 6)
wsPad.PaddingBottom = UDim.new(0, 6)
wsPad.PaddingLeft = UDim.new(0, 6)
wsPad.PaddingRight = UDim.new(0, 6)
wsPad.Parent = wsScroll

local wsLayout = Instance.new("UIListLayout")
wsLayout.SortOrder = Enum.SortOrder.LayoutOrder
wsLayout.Padding = UDim.new(0, 5)
wsLayout.Parent = wsScroll

local function rebuildWorkshop()
	clearChildren(wsScroll)
	for i = 1, #EconomyCatalog.RecipeOrder do
		local rId: Types.RecipeId = EconomyCatalog.RecipeOrder[i]
		local recipe = EconomyCatalog.Recipes[rId]
		if recipe ~= nil then
			local row = makeFrame(wsScroll, "Recipe_" .. rId, UDim2.new(1, -4, 0, 46), UDim2.new(0, 0, 0, 0), C_CARD, 6)
			row.LayoutOrder = i

			local inParts: { string } = {}
			local canAfford = true
			for m = 1, #ALL_MATERIALS do
				local mid: Types.MaterialId = ALL_MATERIALS[m]
				local need = recipe.Inputs[mid]
				if need ~= nil and need > 0 then
					table.insert(inParts, string.format("%s x%d", matName(mid), need))
					if invCount(mid) < need then
						canAfford = false
					end
				end
			end

			local alreadyOwned = recipe.OutputTool ~= nil and hasTool(recipe.OutputTool)
			makeLabel(row, recipe.DisplayName, UDim2.new(1, -96, 0, 20), UDim2.new(0, 8, 0, 4), Enum.Font.GothamBold, 12, C_TEXT)
			makeLabel(
				row,
				"In: " .. table.concat(inParts, ", "),
				UDim2.new(1, -96, 0, 18),
				UDim2.new(0, 8, 0, 24),
				Enum.Font.Gotham,
				11,
				C_MUTED
			)

			local btnLabel = if alreadyOwned then "Owned" elseif canAfford then "Craft" else "Need"
			local btnCol = if alreadyOwned then C_SURFACE elseif canAfford then C_GREEN else C_BTN
			local craftBtn = makeBtn(row, btnLabel, UDim2.new(0, 76, 0, 28), UDim2.new(1, -84, 0.5, -14), btnCol, C_TEXT, 12, 6)
			craftBtn.MouseButton1Click:Connect(function()
				if alreadyOwned then
					return
				end
				task.spawn(function()
					local ok, res = pcall(function()
						return ProcessRecipeRF:InvokeServer(rId)
					end)
					if not ok then
						ClientState.ShowToast("Craft failed.", true)
					elseif typeof(res) == "table" then
						local tbl = res :: { [string]: unknown }
						local msg = if typeof(tbl["Message"]) == "string" then tbl["Message"] :: string else "Crafted."
						ClientState.ShowToast(msg, tbl["Success"] == false)
					end
				end)
			end)
		end
	end
end

--------------------------------------------------------------------------------
-- 7. RENDER FUNCTIONS
--------------------------------------------------------------------------------
local function renderWeightPill()
	local eco = ClientState.Economy
	local cur = if eco ~= nil then eco.CarryWeight else 0
	local maxW = if eco ~= nil and eco.MaxCarryWeight > 0 then eco.MaxCarryWeight else EconomyCatalog.BaseMaxCarryWeight
	weightText.Text = string.format("%d/%d kg", math.floor(cur + 0.5), math.floor(maxW + 0.5))
	local ratio = math.clamp(cur / math.max(1, maxW), 0, 1)
	weightFill.Size = UDim2.new(ratio, 0, 1, 0)
	weightFill.BackgroundColor3 = if ratio >= 0.9 then C_DANGER elseif ratio >= 0.7 then C_GOLD else C_GREEN
end

local function renderHotbar()
	for idx = 1, ClientState.MaxQuickSlots do
		local btn = slotButtons[idx]
		local st = slotStrokes[idx]
		clearChildren(btn)

		local isActive = ClientState.ActiveSlotIndex == idx
		btn.BackgroundColor3 = if isActive then C_CARD else C_SURFACE
		st.Color = if isActive then C_ACCENT else C_BORDER
		st.Thickness = if isActive then 2 else 1

		makeLabel(btn, tostring(idx), UDim2.new(0, 14, 0, 12), UDim2.new(0, 3, 0, 2), Enum.Font.GothamBold, 10, C_MUTED)

		local item: ClientState.QuickSlotItem? = ClientState.QuickSlots[idx]
		if item ~= nil then
			local swatchColor = C_ACCENT
			local countText = ""
			if item.Kind == "Block" then
				local mid: Types.MaterialId = if item.MaterialId ~= nil then item.MaterialId else "WoodLog"
				swatchColor = matColor(mid)
				countText = tostring(invCount(mid))
			elseif item.Kind == "Tool" then
				swatchColor = C_GOLD
			elseif item.Kind == "Blueprint" then
				swatchColor = C_CYAN
				countText = "BP"
			elseif item.Kind == "Unit" then
				swatchColor = C_GREEN
				countText = "U"
			end

			local sw = makeFrame(btn, "Swatch", UDim2.new(0, 10, 0, 10), UDim2.new(1, -13, 0, 3), swatchColor, 3)
			sw.BorderSizePixel = 0

			makeLabel(
				btn,
				item.Label,
				UDim2.new(1, -4, 0, 14),
				UDim2.new(0, 2, 0, 16),
				Enum.Font.GothamBold,
				10,
				C_TEXT,
				Enum.TextXAlignment.Center
			)

			if countText ~= "" then
				makeLabel(
					btn,
					countText,
					UDim2.new(1, -4, 0, 12),
					UDim2.new(0, 2, 1, -13),
					Enum.Font.Gotham,
					9,
					C_MUTED,
					Enum.TextXAlignment.Right
				)
			end
		end
	end
end

local function renderMiniPill()
	clearChildren(miniPill)
	local mode = ClientState.Mode
	if mode == "None" then
		miniPill.Visible = false
		return
	end
	miniPill.Visible = true

	local order = 0
	local function addPillBtn(text: string, width: number, bg: Color3, onClick: () -> ())
		order += 1
		local b = makeBtn(miniPill, text, UDim2.new(0, width, 0, 24), UDim2.new(0, 0, 0, 0), bg, C_TEXT, 11, 5)
		b.LayoutOrder = order
		b.MouseButton1Click:Connect(onClick)
	end

	if mode == "UnitDeploy" then
		order += 1
		local lbl = makeLabel(
			miniPill,
			"UNIT DEPLOY: Click Core Assembly",
			UDim2.new(0, 240, 1, 0),
			UDim2.new(0, 0, 0, 0),
			Enum.Font.GothamBold,
			12,
			C_GOLD,
			Enum.TextXAlignment.Center
		)
		lbl.LayoutOrder = order
		addPillBtn("[X] Exit", 64, C_DANGER, function()
			ClientState.SetMode("None")
		end)
		return
	end

	if mode == "UnitMove" then
		order += 1
		local lbl = makeLabel(
			miniPill,
			"UNIT MOVE: Click Ground",
			UDim2.new(0, 180, 1, 0),
			UDim2.new(0, 0, 0, 0),
			Enum.Font.GothamBold,
			12,
			C_GREEN,
			Enum.TextXAlignment.Center
		)
		lbl.LayoutOrder = order
		addPillBtn("[U] Cargo", 74, C_BTN, function()
			ClientState.SetBagOpen(true, "Units")
		end)
		addPillBtn("[X] Exit", 64, C_DANGER, function()
			ClientState.SetMode("None")
		end)
		return
	end

	-- Build / Blueprint modes
	addPillBtn(string.format("[R] %d°", math.floor(ClientState.RotY + 0.5)), 58, C_BTN, function()
		ClientState.StepRotY(15)
	end)
	addPillBtn(string.format("[G] %gs", ClientState.GetGridSnapSize()), 56, C_BTN, function()
		ClientState.CycleGridSnap()
	end)
	addPillBtn(
		if ClientState.CenterSnap then "[F] Ctr:ON" else "[F] Ctr:OFF",
		74,
		if ClientState.CenterSnap then C_GREEN else C_BTN,
		function()
			ClientState.ToggleCenterSnap()
		end
	)
	addPillBtn("[V] Del", 54, if mode == "Demolish" then C_DANGER else C_BTN, function()
		ClientState.SetMode(if mode == "Demolish" then "Place" else "Demolish")
	end)
	addPillBtn("[C] Save", 60, if mode == "SaveBP" then C_CYAN else C_BTN, function()
		ClientState.SetMode(if mode == "SaveBP" then "Place" else "SaveBP")
	end)

	if mode == "Place" then
		local compDef = ComponentCatalog.Get(ClientState.SelectedComponentId)
		local allowed = compDef.AllowedMaterials
		for i = 1, math.min(#allowed, 4) do
			local mid: Types.MaterialId = allowed[i]
			local selected = ClientState.SelectedMaterialId == mid
			addPillBtn(
				string.sub(matName(mid), 1, 5),
				46,
				if selected then C_ACCENT else C_SURFACE,
				function()
					ClientState.SetSelectedMaterial(mid)
				end
			)
		end
	end

	addPillBtn("[X]", 32, C_DANGER, function()
		ClientState.SetMode("None")
	end)
end

local function renderBagContent()
	bagModal.Visible = ClientState.BagOpen
	if not ClientState.BagOpen then
		closePinPicker()
		return
	end

	for i = 1, #BAG_TABS do
		local tid: ClientState.BagTab = BAG_TABS[i]
		local tb = tabButtons[tid]
		tb.BackgroundColor3 = if ClientState.BagTab == tid then C_ACCENT else C_BTN
	end

	if pendingPinItem == nil then
		closePinPicker()
	end

	clearChildren(bagScroll)
	local tab = ClientState.BagTab

	if tab == "Resources" then
		local grid = makeFrame(bagScroll, "ResGrid", UDim2.new(1, -4, 0, 210), UDim2.new(0, 0, 0, 0), C_SURFACE, 0)
		grid.BackgroundTransparency = 1
		grid.LayoutOrder = 1
		local gl = Instance.new("UIGridLayout")
		gl.CellSize = UDim2.new(0.49, 0, 0, 44)
		gl.CellPadding = UDim2.new(0.02, 0, 0, 6)
		gl.SortOrder = Enum.SortOrder.LayoutOrder
		gl.Parent = grid

		for i = 1, #ALL_MATERIALS do
			local mid: Types.MaterialId = ALL_MATERIALS[i]
			local qty = invCount(mid)
			local wt = qty * matWeight(mid)
			local card = makeFrame(grid, "Mat_" .. mid, UDim2.new(1, 0, 1, 0), UDim2.new(0, 0, 0, 0), C_CARD, 6)
			card.LayoutOrder = i
			makeFrame(card, "Swatch", UDim2.new(0, 14, 0, 28), UDim2.new(0, 8, 0.5, -14), matColor(mid), 4)
			makeLabel(card, matName(mid), UDim2.new(1, -90, 0, 20), UDim2.new(0, 28, 0, 4), Enum.Font.GothamBold, 12, C_TEXT)
			makeLabel(card, string.format("%.1f kg", wt), UDim2.new(1, -90, 0, 16), UDim2.new(0, 28, 0, 24), Enum.Font.Gotham, 10, C_MUTED)
			makeLabel(
				card,
				"x" .. tostring(qty),
				UDim2.new(0, 56, 1, 0),
				UDim2.new(1, -62, 0, 0),
				Enum.Font.GothamBold,
				14,
				C_TEXT,
				Enum.TextXAlignment.Right
			)
		end
		return
	end

	if tab == "Tools" then
		for i = 1, #EconomyCatalog.ToolOrder do
			local tid: Types.ToolId = EconomyCatalog.ToolOrder[i]
			local def = EconomyCatalog.Tools[tid]
			if def ~= nil then
				local owned = hasTool(tid)
				local equipped = ClientState.Economy ~= nil and ClientState.Economy.EquippedTool == tid
				local row = makeFrame(bagScroll, "Tool_" .. tid, UDim2.new(1, -4, 0, 44), UDim2.new(0, 0, 0, 0), C_CARD, 6)
				row.LayoutOrder = i
				makeLabel(row, def.DisplayName, UDim2.new(1, -170, 0, 20), UDim2.new(0, 10, 0, 4), Enum.Font.GothamBold, 12, C_TEXT)
				makeLabel(
					row,
					if equipped then "Equipped" elseif owned then "Owned" else "Craft at Workshop",
					UDim2.new(1, -170, 0, 16),
					UDim2.new(0, 10, 0, 24),
					Enum.Font.Gotham,
					10,
					if equipped then C_GREEN else C_MUTED
				)

				if owned then
					local eqBtn = makeBtn(
						row,
						if equipped then "Active" else "Equip",
						UDim2.new(0, 68, 0, 26),
						UDim2.new(1, -134, 0.5, -13),
						if equipped then C_GREEN else C_ACCENT,
						C_TEXT,
						11,
						5
					)
					eqBtn.MouseButton1Click:Connect(function()
						ClientState.SetMode("None")
						task.spawn(function()
							pcall(function()
								EquipToolRF:InvokeServer(tid)
							end)
						end)
					end)

					local pinBtn = makeBtn(row, "[Pin]", UDim2.new(0, 52, 0, 26), UDim2.new(1, -60, 0.5, -13), C_BTN, C_GOLD, 11, 5)
					pinBtn.MouseButton1Click:Connect(function()
						openPinPicker({
							Kind = "Tool",
							Id = tid,
							Label = SHORT_TOOLS[tid] or def.DisplayName,
							MaterialId = nil,
						})
					end)
				end
			end
		end
		return
	end

	if tab == "Blocks" then
		local actionsRow = makeFrame(bagScroll, "BlockActions", UDim2.new(1, -4, 0, 32), UDim2.new(0, 0, 0, 0), C_CARD, 6)
		actionsRow.LayoutOrder = 1
		local delBtn = makeBtn(actionsRow, "[V] Demolish Mode", UDim2.new(0, 136, 0, 24), UDim2.new(0, 6, 0.5, -12), C_DANGER, C_TEXT, 11, 5)
		delBtn.MouseButton1Click:Connect(function()
			ClientState.SetMode("Demolish")
		end)
		local saveBtn = makeBtn(actionsRow, "[C] Save Blueprint", UDim2.new(0, 136, 0, 24), UDim2.new(0, 148, 0.5, -12), C_CYAN, C_BG, 11, 5)
		saveBtn.MouseButton1Click:Connect(function()
			ClientState.SetMode("SaveBP")
		end)

		local order = 2
		local function addBlockGroup(heading: string, unitOnly: boolean)
			order += 1
			local hdr = makeLabel(bagScroll, heading, UDim2.new(1, -4, 0, 18), UDim2.new(0, 0, 0, 0), Enum.Font.GothamBold, 11, C_GOLD)
			hdr.LayoutOrder = order

			for i = 1, #BuildCatalog.ComponentOrder do
				local cid: Types.ComponentId = BuildCatalog.ComponentOrder[i]
				if BuildCatalog.IsUnitComponent(cid) == unitOnly then
					local def = ComponentCatalog.Get(cid)
					order += 1
					local curMat: Types.MaterialId = chosenBlockMat[cid] or def.DefaultMaterial
					local row = makeFrame(bagScroll, "Blk_" .. cid, UDim2.new(1, -4, 0, 48), UDim2.new(0, 0, 0, 0), C_CARD, 6)
					row.LayoutOrder = order

					makeLabel(row, def.DisplayName, UDim2.new(0, 130, 0, 20), UDim2.new(0, 8, 0, 4), Enum.Font.GothamBold, 12, C_TEXT)

					local matRow = makeFrame(row, "Mats", UDim2.new(0, 260, 0, 20), UDim2.new(0, 8, 0, 24), C_CARD, 0)
					matRow.BackgroundTransparency = 1
					local ml = Instance.new("UIListLayout")
					ml.FillDirection = Enum.FillDirection.Horizontal
					ml.SortOrder = Enum.SortOrder.LayoutOrder
					ml.Padding = UDim.new(0, 3)
					ml.Parent = matRow

					for mIdx = 1, #def.AllowedMaterials do
						local mid: Types.MaterialId = def.AllowedMaterials[mIdx]
						local mp = makeBtn(
							matRow,
							string.sub(matName(mid), 1, 5),
							UDim2.new(0, 46, 0, 18),
							UDim2.new(0, 0, 0, 0),
							if curMat == mid then C_ACCENT else C_SURFACE,
							C_TEXT,
							10,
							4
						)
						mp.LayoutOrder = mIdx
						mp.MouseButton1Click:Connect(function()
							chosenBlockMat[cid] = mid
							renderBagContent()
						end)
					end

					local placeBtn = makeBtn(row, "[Place]", UDim2.new(0, 62, 0, 26), UDim2.new(1, -126, 0.5, -13), C_GREEN, C_TEXT, 11, 5)
					placeBtn.MouseButton1Click:Connect(function()
						ClientState.SetSelectedBlock(cid, curMat)
						ClientState.SetMode("Place")
					end)

					local pinBtn = makeBtn(row, "[Pin]", UDim2.new(0, 52, 0, 26), UDim2.new(1, -58, 0.5, -13), C_BTN, C_GOLD, 11, 5)
					pinBtn.MouseButton1Click:Connect(function()
						openPinPicker({
							Kind = "Block",
							Id = cid,
							Label = SHORT_BLOCKS[cid] or def.DisplayName,
							MaterialId = curMat,
						})
					end)
				end
			end
		end

		addBlockGroup("STRUCTURES", false)
		addBlockGroup("CONSTRUCTS (UNITS)", true)
		return
	end

	if tab == "Blueprints" then
		local topRow = makeFrame(bagScroll, "BPTop", UDim2.new(1, -4, 0, 32), UDim2.new(0, 0, 0, 0), C_CARD, 6)
		topRow.LayoutOrder = 1
		local newBpBtn = makeBtn(topRow, "[C] Save New BP", UDim2.new(0, 140, 0, 24), UDim2.new(0, 6, 0.5, -12), C_CYAN, C_BG, 11, 5)
		newBpBtn.MouseButton1Click:Connect(function()
			ClientState.SetMode("SaveBP")
		end)

		if #ClientState.Blueprints == 0 then
			local empty = makeLabel(
				bagScroll,
				"No saved blueprints yet. Click [C] Save New BP and click any structure.",
				UDim2.new(1, -8, 0, 28),
				UDim2.new(0, 0, 0, 0),
				Enum.Font.Gotham,
				11,
				C_MUTED
			)
			empty.LayoutOrder = 2
			return
		end

		for i = 1, #ClientState.Blueprints do
			local bp = ClientState.Blueprints[i]
			local row = makeFrame(bagScroll, "BP_" .. bp.BlueprintId, UDim2.new(1, -4, 0, 48), UDim2.new(0, 0, 0, 0), C_CARD, 6)
			row.LayoutOrder = i + 1

			makeLabel(
				row,
				string.format("%s (%d parts)", bp.Name, #bp.Parts),
				UDim2.new(1, -186, 0, 20),
				UDim2.new(0, 8, 0, 4),
				Enum.Font.GothamBold,
				12,
				C_TEXT
			)
			makeLabel(
				row,
				blueprintCostSummary(bp),
				UDim2.new(1, -186, 0, 16),
				UDim2.new(0, 8, 0, 26),
				Enum.Font.Gotham,
				10,
				C_MUTED
			)

			local stampBtn = makeBtn(row, "[Stamp]", UDim2.new(0, 58, 0, 26), UDim2.new(1, -174, 0.5, -13), C_GREEN, C_TEXT, 11, 5)
			stampBtn.MouseButton1Click:Connect(function()
				ClientState.SetSelectedBlueprint(bp.BlueprintId)
				ClientState.SetMode("StampBP")
			end)

			local pinBtn = makeBtn(row, "[Pin]", UDim2.new(0, 48, 0, 26), UDim2.new(1, -112, 0.5, -13), C_BTN, C_GOLD, 11, 5)
			pinBtn.MouseButton1Click:Connect(function()
				openPinPicker({
					Kind = "Blueprint",
					Id = bp.BlueprintId,
					Label = string.sub(bp.Name, 1, 6),
					MaterialId = nil,
				})
			end)

			local delBtn = makeBtn(row, "[Del]", UDim2.new(0, 50, 0, 26), UDim2.new(1, -58, 0.5, -13), C_DANGER, C_TEXT, 11, 5)
			delBtn.MouseButton1Click:Connect(function()
				task.spawn(function()
					local ok, res = pcall(function()
						return DeleteBlueprintRF:InvokeServer(bp.BlueprintId)
					end)
					if not ok then
						ClientState.ShowToast("Delete blueprint failed.", true)
					elseif typeof(res) == "table" then
						local r = res :: Types.BlueprintActionResult
						ClientState.ShowToast(r.Message, not r.Success)
					end
				end)
			end)
		end
		return
	end

	-- Units Compartment
	local topUnitBar = makeFrame(bagScroll, "UnitTopBar", UDim2.new(1, -4, 0, 34), UDim2.new(0, 0, 0, 0), C_CARD, 6)
	topUnitBar.LayoutOrder = 1

	local deployBtn = makeBtn(topUnitBar, "[Deploy Mode]", UDim2.new(0, 128, 0, 26), UDim2.new(0, 6, 0.5, -13), C_GOLD, C_BG, 12, 5)
	deployBtn.MouseButton1Click:Connect(function()
		ClientState.SetMode("UnitDeploy")
	end)

	makeLabel(
		topUnitBar,
		string.format("Deployed Units: %d / 6", #ClientState.Units),
		UDim2.new(1, -148, 1, 0),
		UDim2.new(0, 142, 0, 0),
		Enum.Font.GothamMedium,
		11,
		C_MUTED
	)

	local order = 2
	local selectedUnit: Types.UnitSnapshot? = nil

	if #ClientState.Units == 0 then
		order += 1
		local empty = makeLabel(
			bagScroll,
			"No active units. Click [Deploy Mode] and click a build containing a Unit Core.",
			UDim2.new(1, -8, 0, 28),
			UDim2.new(0, 0, 0, 0),
			Enum.Font.Gotham,
			11,
			C_MUTED
		)
		empty.LayoutOrder = order
		return
	end

	for i = 1, #ClientState.Units do
		local u = ClientState.Units[i]
		if ClientState.SelectedUnitId == nil then
			ClientState.SelectedUnitId = u.UnitId
		end
		local isSel = ClientState.SelectedUnitId == u.UnitId
		if isSel then
			selectedUnit = u
		end

		order += 1
		local row = makeFrame(
			bagScroll,
			"Unit_" .. u.UnitId,
			UDim2.new(1, -4, 0, 50),
			UDim2.new(0, 0, 0, 0),
			if isSel then Color3.fromRGB(34, 62, 50) else C_CARD,
			6
		)
		row.LayoutOrder = order
		if isSel then
			stroke(row, C_GREEN, 1.2)
		end

		local selOverlay = makeBtn(row, "", UDim2.new(1, -196, 1, 0), UDim2.new(0, 0, 0, 0), C_CARD, C_TEXT, 11, 0)
		selOverlay.BackgroundTransparency = 1
		selOverlay.MouseButton1Click:Connect(function()
			ClientState.SetSelectedUnit(u.UnitId)
			renderBagContent()
		end)

		makeLabel(
			row,
			string.format(
				"%s  (Spd %.1f | Cargo %d/%d kg)",
				u.Name,
				u.Stats.MaxMoveSpeed,
				math.floor(u.Stats.CargoWeight + 0.5),
				math.floor(u.Stats.CargoCapacity + 0.5)
			),
			UDim2.new(1, -198, 0, 20),
			UDim2.new(0, 8, 0, 5),
			Enum.Font.GothamBold,
			11,
			C_TEXT
		)
		makeLabel(row, u.Stats.StatusNote, UDim2.new(1, -198, 0, 16), UDim2.new(0, 8, 0, 27), Enum.Font.Gotham, 10, C_MUTED)

		local moveBtn = makeBtn(row, "[Move]", UDim2.new(0, 56, 0, 26), UDim2.new(1, -184, 0.5, -13), C_GREEN, C_TEXT, 11, 5)
		moveBtn.MouseButton1Click:Connect(function()
			ClientState.SetSelectedUnit(u.UnitId)
			ClientState.SetMode("UnitMove")
		end)

		local pinBtn = makeBtn(row, "[Pin]", UDim2.new(0, 48, 0, 26), UDim2.new(1, -124, 0.5, -13), C_BTN, C_GOLD, 11, 5)
		pinBtn.MouseButton1Click:Connect(function()
			openPinPicker({
				Kind = "Unit",
				Id = u.UnitId,
				Label = string.sub(u.Name, 1, 6),
				MaterialId = nil,
			})
		end)

		local recallBtn = makeBtn(row, "[Recall]", UDim2.new(0, 66, 0, 26), UDim2.new(1, -72, 0.5, -13), C_DANGER, C_TEXT, 11, 5)
		recallBtn.MouseButton1Click:Connect(function()
			task.spawn(function()
				local ok, res = pcall(function()
					return RecallUnitRF:InvokeServer(u.UnitId)
				end)
				if not ok then
					ClientState.ShowToast("Recall failed.", true)
				elseif typeof(res) == "table" then
					local r = res :: Types.UnitActionResult
					ClientState.ShowToast(r.Message, not r.Success)
				end
			end)
		end)
	end

	-- Compact Cargo Transfer Section
	if selectedUnit ~= nil then
		local unitSnap = selectedUnit
		order += 1
		local cargoHdr = makeLabel(
			bagScroll,
			string.format("CARGO TRANSFER — %s (Bag / Unit, within 28 studs)", unitSnap.Name),
			UDim2.new(1, -4, 0, 18),
			UDim2.new(0, 0, 0, 0),
			Enum.Font.GothamBold,
			11,
			C_GOLD
		)
		cargoHdr.LayoutOrder = order

		for m = 1, #ALL_MATERIALS do
			local mid: Types.MaterialId = ALL_MATERIALS[m]
			order += 1
			local cRow = makeFrame(bagScroll, "Cargo_" .. mid, UDim2.new(1, -4, 0, 28), UDim2.new(0, 0, 0, 0), C_CARD, 5)
			cRow.LayoutOrder = order

			makeLabel(cRow, matName(mid), UDim2.new(0, 110, 1, 0), UDim2.new(0, 8, 0, 0), Enum.Font.GothamMedium, 11, C_TEXT)
			makeLabel(
				cRow,
				string.format("%d / %d", invCount(mid), unitSnap.Cargo[mid] or 0),
				UDim2.new(0, 74, 1, 0),
				UDim2.new(0, 122, 0, 0),
				Enum.Font.Gotham,
				11,
				C_MUTED,
				Enum.TextXAlignment.Center
			)

			local function addTransferBtn(lbl: string, xOff: number, dir: "Deposit" | "Withdraw", amt: number)
				local tb = makeBtn(cRow, lbl, UDim2.new(0, 34, 0, 20), UDim2.new(1, xOff, 0.5, -10), C_BTN, C_TEXT, 10, 4)
				tb.MouseButton1Click:Connect(function()
					task.spawn(function()
						local ok, res = pcall(function()
							return TransferUnitCargoRF:InvokeServer({
								UnitId = unitSnap.UnitId,
								Direction = dir,
								MaterialId = mid,
								Amount = amt,
							})
						end)
						if not ok then
							ClientState.ShowToast("Cargo transfer failed.", true)
						elseif typeof(res) == "table" then
							local r = res :: Types.UnitActionResult
							ClientState.ShowToast(r.Message, not r.Success)
						end
					end)
				end)
			end

			addTransferBtn("-5", -154, "Withdraw", 5)
			addTransferBtn("-1", -116, "Withdraw", 1)
			addTransferBtn("+1", -78, "Deposit", 1)
			addTransferBtn("+5", -40, "Deposit", 5)
		end
	end
end

local function refreshAll()
	renderWeightPill()
	renderHotbar()
	renderMiniPill()
	renderBagContent()
	if isWorkshopOpen then
		rebuildWorkshop()
	end
end

--------------------------------------------------------------------------------
-- 8. INPUT & EVENT BINDINGS (Letter-First, NO Tab, NO Esc)
--------------------------------------------------------------------------------
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end

	for idx = 1, #DIGIT_KEYS do
		if input.KeyCode == DIGIT_KEYS[idx] then
			activateSlot(idx)
			return
		end
	end

	if input.KeyCode == Enum.KeyCode.I then
		ClientState.SetBagOpen(not ClientState.BagOpen, nil)
	elseif input.KeyCode == Enum.KeyCode.B then
		if ClientState.BagOpen and ClientState.BagTab == "Blocks" then
			ClientState.SetBagOpen(false, nil)
		else
			ClientState.SetBagOpen(true, "Blocks")
		end
	elseif input.KeyCode == Enum.KeyCode.N then
		if ClientState.BagOpen and ClientState.BagTab == "Blueprints" then
			ClientState.SetBagOpen(false, nil)
		else
			ClientState.SetBagOpen(true, "Blueprints")
		end
	elseif input.KeyCode == Enum.KeyCode.U then
		if ClientState.BagOpen and ClientState.BagTab == "Units" then
			ClientState.SetBagOpen(false, nil)
		else
			ClientState.SetBagOpen(true, "Units")
		end
	elseif input.KeyCode == Enum.KeyCode.X then
		if isWorkshopOpen then
			isWorkshopOpen = false
			workshopModal.Visible = false
		elseif ClientState.BagOpen then
			ClientState.SetBagOpen(false, nil)
		elseif ClientState.Mode ~= "None" then
			ClientState.SetMode("None")
		end
	end
end)

ClientState.OnChanged(function(eventName: string)
	if eventName == "Toast" then
		local t = ClientState.LastToast
		if t ~= nil then
			showToastBanner(t.Message, t.IsError)
		end
		return
	end
	refreshAll()
end)

EconomyUpdatedRE.OnClientEvent:Connect(function(rawSnap: unknown)
	if typeof(rawSnap) == "table" then
		ClientState.SetEconomy(rawSnap :: Types.PlayerEconomySnapshot)
	end
end)

ToastNotificationRE.OnClientEvent:Connect(function(rawMsg: unknown)
	if typeof(rawMsg) == "string" then
		ClientState.ShowToast(rawMsg, false)
	end
end)

OpenWorkshopUIRE.OnClientEvent:Connect(function()
	ClientState.SetBagOpen(false, nil)
	ClientState.SetMode("None")
	isWorkshopOpen = true
	workshopModal.Visible = true
	rebuildWorkshop()
end)

task.spawn(function()
	local ok, res = pcall(function()
		return GetEconomySnapshotRF:InvokeServer()
	end)
	if ok and typeof(res) == "table" then
		ClientState.SetEconomy(res :: Types.PlayerEconomySnapshot)
	else
		refreshAll()
	end
end)

print("[War-Ever] EconomyHUD 0.5.5 active")
