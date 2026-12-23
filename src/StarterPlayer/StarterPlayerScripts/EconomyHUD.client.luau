--!strict
-- src/StarterPlayer/StarterPlayerScripts/EconomyHUD.client.luau
-- Procedural dark HUD (Compact Collapsible Top Resource Bar, Tool Hotbar, Toast Banner, Workshop & Forge Modal)
-- for War-Ever (Prototype 0.3.1).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

-- Ensure Shared modules have replicated before static require() calls.
local sharedFolder: Instance? = ReplicatedStorage:WaitForChild("Shared", 15)
if sharedFolder == nil then
	error("[War-Ever][EconomyHUD] Timed out waiting for ReplicatedStorage.Shared")
end
sharedFolder:WaitForChild("Types", 15)
sharedFolder:WaitForChild("MaterialCatalog", 15)
sharedFolder:WaitForChild("EconomyCatalog", 15)

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local EconomyCatalog = require(ReplicatedStorage.Shared.EconomyCatalog)

type MaterialChipUI = {
	CountLabel: TextLabel,
}

type ToolChipUI = {
	Button: TextButton,
	Stroke: UIStroke,
}

type RecipeCardUI = {
	Recipe: Types.RecipeDef,
	CostLabel: TextLabel,
	ActionButton: TextButton,
}

local localPlayer: Player? = Players.LocalPlayer
if localPlayer == nil then
	return
end

local playerGuiInst: Instance? = localPlayer:WaitForChild("PlayerGui", 15)
if playerGuiInst == nil or not playerGuiInst:IsA("PlayerGui") then
	error("[War-Ever][EconomyHUD] Missing PlayerGui")
end
local playerGui: PlayerGui = playerGuiInst

local function waitForFolder(parent: Instance, folderName: string): Folder
	local inst: Instance? = parent:WaitForChild(folderName, 15)
	if inst == nil or not inst:IsA("Folder") then
		error(`[War-Ever][EconomyHUD] Missing Folder '{folderName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteEvent(parent: Instance, remoteName: string): RemoteEvent
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteEvent") then
		error(`[War-Ever][EconomyHUD] Missing RemoteEvent '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteFunction(parent: Instance, remoteName: string): RemoteFunction
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteFunction") then
		error(`[War-Ever][EconomyHUD] Missing RemoteFunction '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local remotesFolder = waitForFolder(ReplicatedStorage, "Remotes")
local EconomyUpdatedRemote = waitForRemoteEvent(remotesFolder, "EconomyUpdated")
local ToastNotificationRemote = waitForRemoteEvent(remotesFolder, "ToastNotification")
local OpenWorkshopUIRemote = waitForRemoteEvent(remotesFolder, "OpenWorkshopUI")

local GetEconomySnapshotRemote = waitForRemoteFunction(remotesFolder, "GetEconomySnapshot")
local ProcessRecipeRemote = waitForRemoteFunction(remotesFolder, "ProcessRecipe")
local EquipToolRemote = waitForRemoteFunction(remotesFolder, "EquipTool")

local ALL_MATERIAL_IDS: { Types.MaterialId } = MaterialCatalog.GetAllIds()
local TOOL_ORDER: { Types.ToolId } = EconomyCatalog.ToolOrder
local RECIPE_ORDER: { Types.RecipeId } = EconomyCatalog.RecipeOrder

local MATERIAL_SHORT_LABELS: { [Types.MaterialId]: string } = {
	WoodLog = "Log",
	WoodPlank = "Plank",
	Stone = "Stone",
	StoneBlock = "Block",
	ClayBrick = "Brick",
	IronOre = "Ore",
	Coal = "Coal",
	IronIngot = "Ingot",
}

local HOTKEY_SLOTS: { [Enum.KeyCode]: number? } = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.Five] = 5,
}

-- Theme Palette
local COLOR_BG_DARK = Color3.fromRGB(18, 22, 28)
local COLOR_BG_PANEL = Color3.fromRGB(26, 32, 42)
local COLOR_BG_CARD = Color3.fromRGB(34, 41, 54)
local COLOR_STROKE = Color3.fromRGB(58, 68, 86)
local COLOR_TEXT_PRIMARY = Color3.fromRGB(238, 242, 248)
local COLOR_TEXT_MUTED = Color3.fromRGB(162, 174, 192)
local COLOR_WEIGHT_NORMAL = Color3.fromRGB(72, 174, 134)
local COLOR_WEIGHT_AMBER = Color3.fromRGB(236, 170, 44)
local COLOR_WEIGHT_CRITICAL = Color3.fromRGB(224, 78, 66)
local COLOR_EQUIPPED_BG = Color3.fromRGB(38, 68, 56)
local COLOR_EQUIPPED_STROKE = Color3.fromRGB(84, 212, 138)
local COLOR_AFFORDABLE = Color3.fromRGB(46, 156, 94)
local COLOR_UNAVAILABLE = Color3.fromRGB(64, 70, 82)
local COLOR_OWNED = Color3.fromRGB(46, 66, 88)
local COLOR_CLOSE = Color3.fromRGB(186, 64, 64)

local function addCorner(parent: Instance, radius: number): UICorner
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
	return corner
end

local function addStroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

-- Remove any existing HUD copy for idempotent startup.
local existingGui: Instance? = playerGui:FindFirstChild("WarEverHUD")
if existingGui ~= nil then
	existingGui:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "WarEverHUD"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

-- === 1. Compact Collapsible Top Resource Bar ===
local topBar = Instance.new("Frame")
topBar.Name = "TopResourceBar"
topBar.AnchorPoint = Vector2.new(0.5, 0)
topBar.Position = UDim2.new(0.5, 0, 0, 6)
topBar.Size = UDim2.new(0, 0, 0, 36)
topBar.AutomaticSize = Enum.AutomaticSize.X
topBar.BackgroundColor3 = COLOR_BG_DARK
topBar.BackgroundTransparency = 0.16
topBar.BorderSizePixel = 0
topBar.Parent = screenGui
addCorner(topBar, 10)
addStroke(topBar, COLOR_STROKE, 1)

local topBarContent = Instance.new("Frame")
topBarContent.Name = "TopBarContent"
topBarContent.Position = UDim2.new(0, 0, 0, 0)
topBarContent.Size = UDim2.new(0, 0, 0, 30)
topBarContent.AutomaticSize = Enum.AutomaticSize.X
topBarContent.BackgroundTransparency = 1
topBarContent.Parent = topBar

local topBarPadding = Instance.new("UIPadding")
topBarPadding.PaddingLeft = UDim.new(0, 8)
topBarPadding.PaddingRight = UDim.new(0, 6)
topBarPadding.Parent = topBarContent

local topBarLayout = Instance.new("UIListLayout")
topBarLayout.FillDirection = Enum.FillDirection.Horizontal
topBarLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
topBarLayout.VerticalAlignment = Enum.VerticalAlignment.Center
topBarLayout.Padding = UDim.new(0, 6)
topBarLayout.SortOrder = Enum.SortOrder.LayoutOrder
topBarLayout.Parent = topBarContent

local resourcesRow = Instance.new("Frame")
resourcesRow.Name = "ResourcesRow"
resourcesRow.LayoutOrder = 1
resourcesRow.Size = UDim2.new(0, 0, 0, 24)
resourcesRow.AutomaticSize = Enum.AutomaticSize.X
resourcesRow.BackgroundTransparency = 1
resourcesRow.Parent = topBarContent

local resourcesLayout = Instance.new("UIListLayout")
resourcesLayout.FillDirection = Enum.FillDirection.Horizontal
resourcesLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
resourcesLayout.VerticalAlignment = Enum.VerticalAlignment.Center
resourcesLayout.Padding = UDim.new(0, 4)
resourcesLayout.SortOrder = Enum.SortOrder.LayoutOrder
resourcesLayout.Parent = resourcesRow

local materialChips: { [Types.MaterialId]: MaterialChipUI? } = {}

for i = 1, #ALL_MATERIAL_IDS do
	local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
	local matDef = MaterialCatalog.Get(matId)
	local shortLabel = MATERIAL_SHORT_LABELS[matId]

	local chip = Instance.new("Frame")
	chip.Name = `Chip_{matId}`
	chip.LayoutOrder = i
	chip.Size = UDim2.new(0, 0, 0, 22)
	chip.AutomaticSize = Enum.AutomaticSize.X
	chip.BackgroundColor3 = COLOR_BG_PANEL
	chip.BackgroundTransparency = 0.25
	chip.BorderSizePixel = 0
	chip.Parent = resourcesRow
	addCorner(chip, 5)

	local chipPadding = Instance.new("UIPadding")
	chipPadding.PaddingLeft = UDim.new(0, 5)
	chipPadding.PaddingRight = UDim.new(0, 6)
	chipPadding.Parent = chip

	local chipLayout = Instance.new("UIListLayout")
	chipLayout.FillDirection = Enum.FillDirection.Horizontal
	chipLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	chipLayout.Padding = UDim.new(0, 4)
	chipLayout.SortOrder = Enum.SortOrder.LayoutOrder
	chipLayout.Parent = chip

	local swatch = Instance.new("Frame")
	swatch.Name = "Swatch"
	swatch.LayoutOrder = 1
	swatch.Size = UDim2.new(0, 8, 0, 8)
	swatch.BackgroundColor3 = matDef.Color
	swatch.BorderSizePixel = 0
	swatch.Parent = chip
	addCorner(swatch, 3)

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "NameLabel"
	nameLabel.LayoutOrder = 2
	nameLabel.Size = UDim2.new(0, 0, 1, 0)
	nameLabel.AutomaticSize = Enum.AutomaticSize.X
	nameLabel.BackgroundTransparency = 1
	nameLabel.Font = Enum.Font.GothamMedium
	nameLabel.Text = shortLabel
	nameLabel.TextColor3 = COLOR_TEXT_MUTED
	nameLabel.TextSize = 11
	nameLabel.Parent = chip

	local countLabel = Instance.new("TextLabel")
	countLabel.Name = "CountLabel"
	countLabel.LayoutOrder = 3
	countLabel.Size = UDim2.new(0, 0, 1, 0)
	countLabel.AutomaticSize = Enum.AutomaticSize.X
	countLabel.BackgroundTransparency = 1
	countLabel.Font = Enum.Font.GothamBold
	countLabel.Text = "0"
	countLabel.TextColor3 = COLOR_TEXT_PRIMARY
	countLabel.TextSize = 12
	countLabel.Parent = chip

	materialChips[matId] = {
		CountLabel = countLabel,
	}
end

local weightLabel = Instance.new("TextLabel")
weightLabel.Name = "WeightLabel"
weightLabel.LayoutOrder = 2
weightLabel.Size = UDim2.new(0, 0, 0, 22)
weightLabel.AutomaticSize = Enum.AutomaticSize.X
weightLabel.BackgroundTransparency = 1
weightLabel.Font = Enum.Font.GothamBold
weightLabel.Text = `0/{EconomyCatalog.BaseMaxCarryWeight} kg`
weightLabel.TextColor3 = COLOR_TEXT_PRIMARY
weightLabel.TextSize = 12
weightLabel.Parent = topBarContent

local collapseButton = Instance.new("TextButton")
collapseButton.Name = "CollapseButton"
collapseButton.LayoutOrder = 3
collapseButton.Size = UDim2.new(0, 22, 0, 22)
collapseButton.BackgroundColor3 = COLOR_BG_PANEL
collapseButton.BackgroundTransparency = 0.2
collapseButton.BorderSizePixel = 0
collapseButton.Font = Enum.Font.GothamBold
collapseButton.Text = "▴"
collapseButton.TextColor3 = COLOR_TEXT_MUTED
collapseButton.TextSize = 12
collapseButton.AutoButtonColor = true
collapseButton.Parent = topBarContent
addCorner(collapseButton, 5)

local weightTrack = Instance.new("Frame")
weightTrack.Name = "WeightTrack"
weightTrack.AnchorPoint = Vector2.new(0, 1)
weightTrack.Position = UDim2.new(0, 8, 1, -2)
weightTrack.Size = UDim2.new(1, -16, 0, 4)
weightTrack.BackgroundColor3 = COLOR_BG_PANEL
weightTrack.BorderSizePixel = 0
weightTrack.ClipsDescendants = true
weightTrack.Parent = topBar
addCorner(weightTrack, 2)

local weightFill = Instance.new("Frame")
weightFill.Name = "WeightFill"
weightFill.Position = UDim2.new(0, 0, 0, 0)
weightFill.Size = UDim2.new(0, 0, 1, 0)
weightFill.BackgroundColor3 = COLOR_WEIGHT_NORMAL
weightFill.BorderSizePixel = 0
weightFill.Parent = weightTrack
addCorner(weightFill, 2)

local isTopBarCollapsed = false

collapseButton.Activated:Connect(function()
	isTopBarCollapsed = not isTopBarCollapsed
	resourcesRow.Visible = not isTopBarCollapsed
	collapseButton.Text = if isTopBarCollapsed then "▾" else "▴"
end)

-- === 2. Center-Top Toast Banner ===
local toastFrame = Instance.new("Frame")
toastFrame.Name = "ToastBanner"
toastFrame.AnchorPoint = Vector2.new(0.5, 0)
toastFrame.Position = UDim2.new(0.5, 0, 0, 48)
toastFrame.Size = UDim2.new(0, 0, 0, 34)
toastFrame.AutomaticSize = Enum.AutomaticSize.X
toastFrame.BackgroundColor3 = COLOR_BG_DARK
toastFrame.BackgroundTransparency = 1
toastFrame.BorderSizePixel = 0
toastFrame.Visible = false
toastFrame.ZIndex = 10
toastFrame.Parent = screenGui
addCorner(toastFrame, 8)

local toastStroke = addStroke(toastFrame, COLOR_EQUIPPED_STROKE, 1.25)
toastStroke.Transparency = 1

local toastPadding = Instance.new("UIPadding")
toastPadding.PaddingLeft = UDim.new(0, 16)
toastPadding.PaddingRight = UDim.new(0, 16)
toastPadding.Parent = toastFrame

local toastLabel = Instance.new("TextLabel")
toastLabel.Name = "ToastText"
toastLabel.Size = UDim2.new(0, 0, 1, 0)
toastLabel.AutomaticSize = Enum.AutomaticSize.X
toastLabel.BackgroundTransparency = 1
toastLabel.Font = Enum.Font.GothamBold
toastLabel.Text = ""
toastLabel.TextColor3 = COLOR_TEXT_PRIMARY
toastLabel.TextTransparency = 1
toastLabel.TextSize = 13
toastLabel.ZIndex = 11
toastLabel.Parent = toastFrame

local toastGeneration = 0
local activeToastTweens: { Tween } = {}

local function cancelActiveToastTweens(): ()
	for i = 1, #activeToastTweens do
		activeToastTweens[i]:Cancel()
	end
	table.clear(activeToastTweens)
end

local function showToast(message: string): ()
	if message == "" then
		return
	end

	toastGeneration += 1
	local currentGen = toastGeneration

	cancelActiveToastTweens()

	toastLabel.Text = message
	toastFrame.Visible = true
	toastFrame.BackgroundTransparency = 0.08
	toastStroke.Transparency = 0.15
	toastLabel.TextTransparency = 0

	task.delay(2.2, function()
		if toastGeneration ~= currentGen then
			return
		end

		local fadeInfo = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		local bgTween = TweenService:Create(toastFrame, fadeInfo, { BackgroundTransparency = 1 })
		local strokeTween = TweenService:Create(toastStroke, fadeInfo, { Transparency = 1 })
		local textTween = TweenService:Create(toastLabel, fadeInfo, { TextTransparency = 1 })

		table.insert(activeToastTweens, bgTween)
		table.insert(activeToastTweens, strokeTween)
		table.insert(activeToastTweens, textTween)

		bgTween:Play()
		strokeTween:Play()
		textTween:Play()

		bgTween.Completed:Connect(function()
			if toastGeneration == currentGen then
				toastFrame.Visible = false
			end
		end)
	end)
end

-- === 3. Bottom-Left Tool Hotbar ===
local toolHotbar = Instance.new("Frame")
toolHotbar.Name = "ToolHotbar"
toolHotbar.AnchorPoint = Vector2.new(0, 1)
toolHotbar.Position = UDim2.new(0, 16, 1, -16)
toolHotbar.Size = UDim2.new(0, 0, 0, 44)
toolHotbar.AutomaticSize = Enum.AutomaticSize.X
toolHotbar.BackgroundColor3 = COLOR_BG_DARK
toolHotbar.BackgroundTransparency = 0.1
toolHotbar.BorderSizePixel = 0
toolHotbar.Parent = screenGui
addCorner(toolHotbar, 10)
addStroke(toolHotbar, COLOR_STROKE, 1.5)

local hotbarPadding = Instance.new("UIPadding")
hotbarPadding.PaddingLeft = UDim.new(0, 8)
hotbarPadding.PaddingRight = UDim.new(0, 8)
hotbarPadding.PaddingTop = UDim.new(0, 6)
hotbarPadding.PaddingBottom = UDim.new(0, 6)
hotbarPadding.Parent = toolHotbar

local hotbarLayout = Instance.new("UIListLayout")
hotbarLayout.FillDirection = Enum.FillDirection.Horizontal
hotbarLayout.VerticalAlignment = Enum.VerticalAlignment.Center
hotbarLayout.Padding = UDim.new(0, 6)
hotbarLayout.SortOrder = Enum.SortOrder.LayoutOrder
hotbarLayout.Parent = toolHotbar

local toolChips: { [Types.ToolId]: ToolChipUI? } = {}

-- === 4. Workshop & Forge Modal ===
local workshopOverlay = Instance.new("Frame")
workshopOverlay.Name = "WorkshopOverlay"
workshopOverlay.Size = UDim2.new(1, 0, 1, 0)
workshopOverlay.BackgroundColor3 = Color3.fromRGB(8, 10, 14)
workshopOverlay.BackgroundTransparency = 0.42
workshopOverlay.BorderSizePixel = 0
workshopOverlay.Visible = false
workshopOverlay.ZIndex = 20
workshopOverlay.Parent = screenGui

local workshopModal = Instance.new("Frame")
workshopModal.Name = "WorkshopModal"
workshopModal.AnchorPoint = Vector2.new(0.5, 0.5)
workshopModal.Position = UDim2.new(0.5, 0, 0.5, 16)
workshopModal.Size = UDim2.new(0, 700, 0, 456)
workshopModal.BackgroundColor3 = COLOR_BG_DARK
workshopModal.BorderSizePixel = 0
workshopModal.ZIndex = 21
workshopModal.Parent = workshopOverlay
addCorner(workshopModal, 12)
addStroke(workshopModal, COLOR_STROKE, 1.5)

local modalHeader = Instance.new("Frame")
modalHeader.Name = "Header"
modalHeader.Size = UDim2.new(1, 0, 0, 48)
modalHeader.BackgroundColor3 = COLOR_BG_PANEL
modalHeader.BorderSizePixel = 0
modalHeader.ZIndex = 22
modalHeader.Parent = workshopModal
addCorner(modalHeader, 12)

local headerTitle = Instance.new("TextLabel")
headerTitle.Name = "Title"
headerTitle.Position = UDim2.new(0, 16, 0, 0)
headerTitle.Size = UDim2.new(1, -64, 1, 0)
headerTitle.BackgroundTransparency = 1
headerTitle.Font = Enum.Font.GothamBold
headerTitle.Text = "Starter Workshop & Forge"
headerTitle.TextColor3 = COLOR_TEXT_PRIMARY
headerTitle.TextSize = 17
headerTitle.TextXAlignment = Enum.TextXAlignment.Left
headerTitle.ZIndex = 23
headerTitle.Parent = modalHeader

local closeButton = Instance.new("TextButton")
closeButton.Name = "CloseButton"
closeButton.AnchorPoint = Vector2.new(1, 0.5)
closeButton.Position = UDim2.new(1, -10, 0.5, 0)
closeButton.Size = UDim2.new(0, 30, 0, 30)
closeButton.BackgroundColor3 = COLOR_CLOSE
closeButton.BorderSizePixel = 0
closeButton.Font = Enum.Font.GothamBold
closeButton.Text = "X"
closeButton.TextColor3 = COLOR_TEXT_PRIMARY
closeButton.TextSize = 14
closeButton.AutoButtonColor = true
closeButton.ZIndex = 23
closeButton.Parent = modalHeader
addCorner(closeButton, 6)

local function createRecipeColumn(name: string, titleText: string, posXScale: number, posXOffset: number): ScrollingFrame
	local column = Instance.new("Frame")
	column.Name = name
	column.Position = UDim2.new(posXScale, posXOffset, 0, 58)
	column.Size = UDim2.new(0.5, -18, 1, -70)
	column.BackgroundColor3 = COLOR_BG_PANEL
	column.BorderSizePixel = 0
	column.ZIndex = 22
	column.Parent = workshopModal
	addCorner(column, 8)
	addStroke(column, COLOR_STROKE, 1)

	local sectionHeader = Instance.new("TextLabel")
	sectionHeader.Name = "SectionTitle"
	sectionHeader.Position = UDim2.new(0, 12, 0, 8)
	sectionHeader.Size = UDim2.new(1, -24, 0, 22)
	sectionHeader.BackgroundTransparency = 1
	sectionHeader.Font = Enum.Font.GothamBold
	sectionHeader.Text = titleText
	sectionHeader.TextColor3 = COLOR_TEXT_PRIMARY
	sectionHeader.TextSize = 14
	sectionHeader.TextXAlignment = Enum.TextXAlignment.Left
	sectionHeader.ZIndex = 23
	sectionHeader.Parent = column

	local listScroll = Instance.new("ScrollingFrame")
	listScroll.Name = "RecipeList"
	listScroll.Position = UDim2.new(0, 8, 0, 34)
	listScroll.Size = UDim2.new(1, -16, 1, -42)
	listScroll.BackgroundTransparency = 1
	listScroll.BorderSizePixel = 0
	listScroll.ScrollBarThickness = 5
	listScroll.ScrollBarImageColor3 = COLOR_STROKE
	listScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	listScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	listScroll.ZIndex = 23
	listScroll.Parent = column

	local listLayout = Instance.new("UIListLayout")
	listLayout.FillDirection = Enum.FillDirection.Vertical
	listLayout.Padding = UDim.new(0, 8)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = listScroll

	return listScroll
end

local processList = createRecipeColumn("MaterialProcessingColumn", "Material Processing", 0, 12)
local toolList = createRecipeColumn("ToolForgingColumn", "Tool Forging", 0.5, 6)

-- === Client Economy State & Server Actions ===
local currentSnapshot: Types.PlayerEconomySnapshot? = nil
local isActionInFlight = false
local recipeCards: { RecipeCardUI } = {}

local function formatRecipeOutput(recipe: Types.RecipeDef): string
	if recipe.Category == "Process" then
		local outMat: Types.MaterialId? = recipe.OutputMaterial
		local outAmt = recipe.OutputAmount
		if outMat ~= nil and outAmt ~= nil then
			return `Output: +{outAmt} {MaterialCatalog.Get(outMat).DisplayName}`
		end
	else
		local outTool: Types.ToolId? = recipe.OutputTool
		if outTool ~= nil then
			return `Unlocks: {EconomyCatalog.Tools[outTool].DisplayName}`
		end
	end
	return ""
end

local function formatRecipeCosts(recipe: Types.RecipeDef, snapshot: Types.PlayerEconomySnapshot?): (string, boolean)
	local parts: { string } = {}
	local canAfford = true

	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local required: number? = recipe.Inputs[matId]
		if required ~= nil and required > 0 then
			local matDef = MaterialCatalog.Get(matId)
			local owned = 0
			if snapshot ~= nil then
				local ownedVal: number? = snapshot.Inventory[matId]
				owned = if ownedVal ~= nil then ownedVal else 0
			end
			if owned < required then
				canAfford = false
			end
			table.insert(parts, `{required} {matDef.DisplayName} ({owned}/{required})`)
		end
	end

	return table.concat(parts, "  +  "), canAfford
end

local function renderHUD(snapshot: Types.PlayerEconomySnapshot): ()
	currentSnapshot = snapshot

	-- Update material chips.
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local chip = materialChips[matId]
		if chip ~= nil then
			local qty: number? = snapshot.Inventory[matId]
			chip.CountLabel.Text = tostring(if qty ~= nil then qty else 0)
		end
	end

	-- Update sleek bottom-edge carry weight bar & inline readout.
	local maxWeight = math.max(1, snapshot.MaxCarryWeight)
	local ratio = math.clamp(snapshot.CarryWeight / maxWeight, 0, 1)
	weightFill.Size = UDim2.new(ratio, 0, 1, 0)
	weightLabel.Text = string.format("%.0f/%.0f kg", snapshot.CarryWeight, maxWeight)

	if ratio >= 0.98 then
		weightFill.BackgroundColor3 = COLOR_WEIGHT_CRITICAL
	elseif ratio >= 0.80 then
		weightFill.BackgroundColor3 = COLOR_WEIGHT_AMBER
	else
		weightFill.BackgroundColor3 = COLOR_WEIGHT_NORMAL
	end

	-- Update owned/equipped tool chips.
	local equippedTool: Types.ToolId = snapshot.EquippedTool
	for i = 1, #TOOL_ORDER do
		local toolId: Types.ToolId = TOOL_ORDER[i]
		local chip = toolChips[toolId]
		if chip ~= nil then
			local isOwned: boolean? = snapshot.OwnedTools[toolId]
			chip.Button.Visible = (isOwned == true)

			local isEquipped = (equippedTool == toolId)
			if isEquipped then
				chip.Button.BackgroundColor3 = COLOR_EQUIPPED_BG
				chip.Stroke.Color = COLOR_EQUIPPED_STROKE
				chip.Stroke.Thickness = 2
			else
				chip.Button.BackgroundColor3 = COLOR_BG_PANEL
				chip.Stroke.Color = COLOR_STROKE
				chip.Stroke.Thickness = 1
			end
		end
	end

	-- Update workshop recipe cards with live affordability & ownership.
	for i = 1, #recipeCards do
		local card = recipeCards[i]
		local recipe = card.Recipe
		local costText, canAfford = formatRecipeCosts(recipe, snapshot)
		card.CostLabel.Text = `Cost: {costText}`

		local alreadyOwnedTool = false
		if recipe.Category == "Tool" then
			local outTool: Types.ToolId? = recipe.OutputTool
			if outTool ~= nil then
				local ownedFlag: boolean? = snapshot.OwnedTools[outTool]
				alreadyOwnedTool = (ownedFlag == true)
			end
		end

		if alreadyOwnedTool then
			card.ActionButton.Text = "Owned"
			card.ActionButton.BackgroundColor3 = COLOR_OWNED
			card.ActionButton.TextColor3 = COLOR_TEXT_MUTED
			card.ActionButton.AutoButtonColor = false
		elseif canAfford then
			card.ActionButton.Text = if recipe.Category == "Tool" then "Forge" else "Process"
			card.ActionButton.BackgroundColor3 = COLOR_AFFORDABLE
			card.ActionButton.TextColor3 = COLOR_TEXT_PRIMARY
			card.ActionButton.AutoButtonColor = true
		else
			card.ActionButton.Text = if recipe.Category == "Tool" then "Forge" else "Process"
			card.ActionButton.BackgroundColor3 = COLOR_UNAVAILABLE
			card.ActionButton.TextColor3 = COLOR_TEXT_MUTED
			card.ActionButton.AutoButtonColor = false
		end
	end
end

local function requestEquipTool(toolId: Types.ToolId): ()
	local snapshot = currentSnapshot
	if snapshot ~= nil then
		local ownedFlag: boolean? = snapshot.OwnedTools[toolId]
		if ownedFlag ~= true then
			return
		end
		if snapshot.EquippedTool == toolId then
			return
		end
	end

	if isActionInFlight then
		return
	end
	isActionInFlight = true

	local ok, result = pcall(function(): Types.ActionResult?
		local res: Types.ActionResult? = EquipToolRemote:InvokeServer(toolId)
		return res
	end)

	isActionInFlight = false

	if ok and result ~= nil then
		showToast(result.Message)
	elseif not ok then
		showToast("Could not equip tool.")
	end
end

local function requestProcessRecipe(recipeId: Types.RecipeId): ()
	if isActionInFlight then
		return
	end
	isActionInFlight = true

	local ok, result = pcall(function(): Types.ActionResult?
		local res: Types.ActionResult? = ProcessRecipeRemote:InvokeServer(recipeId)
		return res
	end)

	isActionInFlight = false

	-- Server already fires ToastNotification on success; surface failure reasons locally.
	if ok and result ~= nil then
		if not result.Success then
			showToast(result.Message)
		end
	elseif not ok then
		showToast("Workshop request failed.")
	end
end

-- Populate Bottom-Left Tool Hotbar chips.
for i = 1, #TOOL_ORDER do
	local toolId: Types.ToolId = TOOL_ORDER[i]
	local toolDef = EconomyCatalog.Tools[toolId]

	local button = Instance.new("TextButton")
	button.Name = `ToolChip_{toolId}`
	button.LayoutOrder = i
	button.Size = UDim2.new(0, 0, 0, 32)
	button.AutomaticSize = Enum.AutomaticSize.X
	button.BackgroundColor3 = COLOR_BG_PANEL
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.Text = `[{i}] {toolDef.DisplayName}`
	button.TextColor3 = COLOR_TEXT_PRIMARY
	button.TextSize = 12
	button.Visible = (toolId == "BareHands")
	button.Parent = toolHotbar
	addCorner(button, 6)

	local chipPadding = Instance.new("UIPadding")
	chipPadding.PaddingLeft = UDim.new(0, 10)
	chipPadding.PaddingRight = UDim.new(0, 10)
	chipPadding.Parent = button

	local stroke = addStroke(button, COLOR_STROKE, 1)

	button.Activated:Connect(function()
		requestEquipTool(toolId)
	end)

	toolChips[toolId] = {
		Button = button,
		Stroke = stroke,
	}
end

-- Populate Workshop & Forge Recipe Cards.
for i = 1, #RECIPE_ORDER do
	local recipeId: Types.RecipeId = RECIPE_ORDER[i]
	local recipe = EconomyCatalog.Recipes[recipeId]
	local targetScroll = if recipe.Category == "Process" then processList else toolList

	local card = Instance.new("Frame")
	card.Name = `Recipe_{recipeId}`
	card.LayoutOrder = i
	card.Size = UDim2.new(1, -6, 0, 78)
	card.BackgroundColor3 = COLOR_BG_CARD
	card.BorderSizePixel = 0
	card.ZIndex = 24
	card.Parent = targetScroll
	addCorner(card, 8)
	addStroke(card, COLOR_STROKE, 1)

	local title = Instance.new("TextLabel")
	title.Name = "RecipeTitle"
	title.Position = UDim2.new(0, 10, 0, 8)
	title.Size = UDim2.new(1, -96, 0, 18)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.Text = recipe.DisplayName
	title.TextColor3 = COLOR_TEXT_PRIMARY
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 25
	title.Parent = card

	local outputLabel = Instance.new("TextLabel")
	outputLabel.Name = "OutputLabel"
	outputLabel.Position = UDim2.new(0, 10, 0, 28)
	outputLabel.Size = UDim2.new(1, -96, 0, 16)
	outputLabel.BackgroundTransparency = 1
	outputLabel.Font = Enum.Font.GothamMedium
	outputLabel.Text = formatRecipeOutput(recipe)
	outputLabel.TextColor3 = COLOR_EQUIPPED_STROKE
	outputLabel.TextSize = 11
	outputLabel.TextXAlignment = Enum.TextXAlignment.Left
	outputLabel.ZIndex = 25
	outputLabel.Parent = card

	local costLabel = Instance.new("TextLabel")
	costLabel.Name = "CostLabel"
	costLabel.Position = UDim2.new(0, 10, 0, 48)
	costLabel.Size = UDim2.new(1, -96, 0, 22)
	costLabel.BackgroundTransparency = 1
	costLabel.Font = Enum.Font.Gotham
	costLabel.Text = ""
	costLabel.TextColor3 = COLOR_TEXT_MUTED
	costLabel.TextSize = 11
	costLabel.TextWrapped = true
	costLabel.TextXAlignment = Enum.TextXAlignment.Left
	costLabel.ZIndex = 25
	costLabel.Parent = card

	local actionButton = Instance.new("TextButton")
	actionButton.Name = "ActionButton"
	actionButton.AnchorPoint = Vector2.new(1, 0.5)
	actionButton.Position = UDim2.new(1, -10, 0.5, 0)
	actionButton.Size = UDim2.new(0, 74, 0, 32)
	actionButton.BackgroundColor3 = COLOR_UNAVAILABLE
	actionButton.BorderSizePixel = 0
	actionButton.Font = Enum.Font.GothamBold
	actionButton.Text = if recipe.Category == "Tool" then "Forge" else "Process"
	actionButton.TextColor3 = COLOR_TEXT_MUTED
	actionButton.TextSize = 12
	actionButton.ZIndex = 25
	actionButton.Parent = card
	addCorner(actionButton, 6)

	actionButton.Activated:Connect(function()
		requestProcessRecipe(recipeId)
	end)

	table.insert(recipeCards, {
		Recipe = recipe,
		CostLabel = costLabel,
		ActionButton = actionButton,
	})
end

-- === Event & Input Bindings ===
closeButton.Activated:Connect(function()
	workshopOverlay.Visible = false
end)

OpenWorkshopUIRemote.OnClientEvent:Connect(function()
	workshopOverlay.Visible = true
end)

EconomyUpdatedRemote.OnClientEvent:Connect(function(snapshot: Types.PlayerEconomySnapshot)
	renderHUD(snapshot)
end)

ToastNotificationRemote.OnClientEvent:Connect(function(rawMessage: unknown)
	if typeof(rawMessage) == "string" then
		showToast(rawMessage)
	end
end)

UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessedEvent: boolean)
	if input.KeyCode == Enum.KeyCode.Escape and workshopOverlay.Visible then
		workshopOverlay.Visible = false
		return
	end

	if gameProcessedEvent then
		return
	end

	local slotIndex: number? = HOTKEY_SLOTS[input.KeyCode]
	if slotIndex ~= nil and slotIndex >= 1 and slotIndex <= #TOOL_ORDER then
		local toolId: Types.ToolId = TOOL_ORDER[slotIndex]
		requestEquipTool(toolId)
	end
end)

-- === Initial Server Snapshot Hydration ===
task.spawn(function()
	local ok, initialSnapshot = pcall(function(): Types.PlayerEconomySnapshot?
		local res: Types.PlayerEconomySnapshot? = GetEconomySnapshotRemote:InvokeServer()
		return res
	end)
	if ok and initialSnapshot ~= nil then
		renderHUD(initialSnapshot)
	end
end)