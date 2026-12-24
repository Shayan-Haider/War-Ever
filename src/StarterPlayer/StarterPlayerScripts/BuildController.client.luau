--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local sharedFolder = ReplicatedStorage:WaitForChild("Shared")
local Types = require(sharedFolder:WaitForChild("Types"))
local MaterialCatalog = require(sharedFolder:WaitForChild("MaterialCatalog"))
local ComponentCatalog = require(sharedFolder:WaitForChild("ComponentCatalog"))
local BuildCatalog = require(sharedFolder:WaitForChild("BuildCatalog"))

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local placePartRemote = remotesFolder:WaitForChild("PlacePart") :: RemoteFunction
local demolishPartRemote = remotesFolder:WaitForChild("DemolishPart") :: RemoteFunction
local saveBlueprintRemote = remotesFolder:WaitForChild("SaveBlueprint") :: RemoteFunction
local listBlueprintsRemote = remotesFolder:WaitForChild("ListBlueprints") :: RemoteFunction
local deleteBlueprintRemote = remotesFolder:WaitForChild("DeleteBlueprint") :: RemoteFunction
local stampBlueprintRemote = remotesFolder:WaitForChild("StampBlueprint") :: RemoteFunction
local blueprintsUpdatedRemote = remotesFolder:WaitForChild("BlueprintsUpdated") :: RemoteEvent
local economyUpdatedRemote = remotesFolder:WaitForChild("EconomyUpdated") :: RemoteEvent
local getEconomySnapshotRemote = remotesFolder:WaitForChild("GetEconomySnapshot") :: RemoteFunction

local assembliesFolder = Workspace:WaitForChild("Assemblies")
local kingdomWorldFolder = Workspace:WaitForChild("KingdomWorld")

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

type BuildMode = "Place" | "Demolish" | "SaveBP" | "StampBP"

local YAW_STEP_DEGREES = 15

local ALL_MATERIAL_IDS: { Types.MaterialId } = {
	"WoodLog" :: Types.MaterialId,
	"WoodPlank" :: Types.MaterialId,
	"Stone" :: Types.MaterialId,
	"StoneBlock" :: Types.MaterialId,
	"ClayBrick" :: Types.MaterialId,
	"IronOre" :: Types.MaterialId,
	"Coal" :: Types.MaterialId,
	"IronIngot" :: Types.MaterialId,
}

local COLOR_VALID = Color3.fromRGB(70, 220, 120)
local COLOR_INVALID = Color3.fromRGB(235, 75, 75)
local COLOR_SAVE_HIGHLIGHT = Color3.fromRGB(0, 215, 255)
local COLOR_ACCENT = Color3.fromRGB(58, 134, 255)
local COLOR_BG_DARK = Color3.fromRGB(22, 24, 30)
local COLOR_BG_PANEL = Color3.fromRGB(32, 36, 46)
local COLOR_BG_BTN = Color3.fromRGB(46, 52, 66)
local COLOR_TEXT = Color3.fromRGB(240, 244, 250)
local COLOR_MUTED = Color3.fromRGB(165, 175, 192)

-- State
local isBuildMode = false
local activeMode: BuildMode = "Place"
local selectedComponent: Types.ComponentId = "Foundation"
local selectedMaterial: Types.MaterialId = "WoodPlank"
local yawDegrees = 0
local gridSnapIndex = 1
local isRequestPending = false
local toastSeq = 0

local playerInventory: { [Types.MaterialId]: number } = {}
local savedBlueprints: { Types.BlueprintData } = {}
local selectedBlueprint: Types.BlueprintData? = nil
local isDrawerOpen = false

-- Target / Preview State
local lastPlacePos: Vector3? = nil
local lastPlaceInRange = false
local hoveredDemolishPart: BasePart? = nil
local hoveredSaveAssembly: Model? = nil
local pendingSaveAssemblyId: string? = nil
local lastStampAnchor: Vector3? = nil
local lastStampInRange = false

-- 3D Preview Instances
local placeGhostPart: Part = Instance.new("Part")
placeGhostPart.Name = "WarEverPlaceGhost"
placeGhostPart.Anchored = true
placeGhostPart.CanCollide = false
placeGhostPart.CanQuery = false
placeGhostPart.CanTouch = false
placeGhostPart.CastShadow = false
placeGhostPart.Transparency = 0.45
placeGhostPart.Parent = nil

local placeGhostBox = Instance.new("SelectionBox")
placeGhostBox.LineThickness = 0.05
placeGhostBox.SurfaceTransparency = 0.85
placeGhostBox.Adornee = placeGhostPart
placeGhostPart.Parent = nil
placeGhostBox.Parent = placeGhostPart

local activeHighlight = Instance.new("Highlight")
activeHighlight.Name = "WarEverBuildHighlight"
activeHighlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
activeHighlight.FillTransparency = 0.65
activeHighlight.OutlineTransparency = 0
activeHighlight.Enabled = false
activeHighlight.Parent = Workspace

local stampGhostModel: Model? = nil
local stampGhostParts: { { Part: Part, Spec: Types.BlueprintPartSpec } } = {}

-- Helpers
local function getGridSnapSize(): number
	local snap = BuildCatalog.GridSnapPresets[gridSnapIndex]
	if snap == nil then
		return 2
	end
	return snap
end

local function snapPlacementPosition(rawPos: Vector3, hitNormal: Vector3, snap: number): Vector3
	local snapped = BuildCatalog.SnapPosition(rawPos, snap)
	if math.abs(hitNormal.Y) > 0.5 then
		-- Ground or top/bottom of a block: snap X/Z to grid, keep Y flush on surface
		return Vector3.new(snapped.X, rawPos.Y, snapped.Z)
	elseif math.abs(hitNormal.X) > 0.5 then
		-- Side face along X: keep X flush, snap Y/Z
		return Vector3.new(rawPos.X, snapped.Y, snapped.Z)
	elseif math.abs(hitNormal.Z) > 0.5 then
		-- Side face along Z: keep Z flush, snap X/Y
		return Vector3.new(snapped.X, snapped.Y, rawPos.Z)
	end
	-- Angled vertical face: keep X/Z flush against surface, snap Y
	return Vector3.new(rawPos.X, snapped.Y, rawPos.Z)
end

local function getCharacterRootPosition(): Vector3?
	local character = localPlayer.Character
	if character == nil then
		return nil
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if hrp ~= nil and hrp:IsA("BasePart") then
		return hrp.Position
	end
	return nil
end

local function getMaterialCount(matId: Types.MaterialId): number
	local count = playerInventory[matId]
	if count == nil then
		return 0
	end
	return count
end

local function getFirstAllowedMaterial(compId: Types.ComponentId): Types.MaterialId
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		if BuildCatalog.IsMaterialAllowedForComponent(compId, matId) then
			return matId
		end
	end
	return "WoodPlank"
end

local function getTotalCostForPair(compId: Types.ComponentId, matId: Types.MaterialId): number
	local costMap = BuildCatalog.GetBuildCost(compId, matId)
	if costMap == nil then
		return 0
	end
	local total = 0
	for i = 1, #ALL_MATERIAL_IDS do
		local mId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local amount = costMap[mId]
		if amount ~= nil and amount > 0 then
			total += amount
		end
	end
	return total
end

local function canAffordCostMap(costMap: { [Types.MaterialId]: number }?): boolean
	if costMap == nil then
		return false
	end
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local needed = costMap[matId]
		if needed ~= nil and needed > 0 then
			if getMaterialCount(matId) < needed then
				return false
			end
		end
	end
	return true
end

local function canAffordPair(compId: Types.ComponentId, matId: Types.MaterialId): boolean
	local costMap = BuildCatalog.GetBuildCost(compId, matId)
	if costMap == nil then
		return false
	end
	for i = 1, #ALL_MATERIAL_IDS do
		local mId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local needed = costMap[mId]
		if needed ~= nil and needed > 0 then
			if getMaterialCount(mId) < needed then
				return false
			end
		end
	end
	return true
end

local function canAffordSingle(): boolean
	return canAffordPair(selectedComponent, selectedMaterial)
end

local function canAffordBlueprint(bp: Types.BlueprintData): boolean
	return canAffordCostMap(bp.TotalCost)
end

local function formatBlueprintCost(bp: Types.BlueprintData): string
	local segments: { string } = {}
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local needed = bp.TotalCost[matId]
		if needed ~= nil and needed > 0 then
			local matDef = MaterialCatalog.TryGet(matId)
			local label = if matDef ~= nil then matDef.DisplayName else matId
			table.insert(segments, string.format("%d %s", needed, label))
		end
	end
	if #segments == 0 then
		return "Free"
	end
	return table.concat(segments, ", ")
end

local function parseInventorySnapshot(raw: unknown)
	if typeof(raw) ~= "table" then
		return
	end
	local tbl = raw :: { [unknown]: unknown }
	local invRaw = tbl["Inventory"]
	if typeof(invRaw) ~= "table" then
		return
	end
	local invTbl = invRaw :: { [unknown]: unknown }
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local val = invTbl[matId]
		if typeof(val) == "number" then
			playerInventory[matId] = val
		else
			playerInventory[matId] = 0
		end
	end
end

local function parseBlueprintList(raw: unknown): { Types.BlueprintData }
	local list: { Types.BlueprintData } = {}
	if typeof(raw) ~= "table" then
		return list
	end
	local rawList = raw :: { [unknown]: unknown }
	for i = 1, #rawList do
		local item = rawList[i]
		if typeof(item) == "table" then
			local bp = item :: Types.BlueprintData
			if typeof(bp.BlueprintId) == "string" and typeof(bp.Name) == "string" and typeof(bp.Parts) == "table" then
				table.insert(list, bp)
			end
		end
	end
	return list
end

local function findAssemblyModelForPart(inst: Instance): Model?
	local current: Instance? = inst
	while current ~= nil and current ~= Workspace do
		if current.Parent == assembliesFolder and current:IsA("Model") then
			return current
		end
		current = current.Parent
	end
	return nil
end

local function destroyStampGhost()
	if stampGhostModel ~= nil then
		stampGhostModel:Destroy()
		stampGhostModel = nil
	end
	table.clear(stampGhostParts)
end

local function buildStampGhost(bp: Types.BlueprintData)
	destroyStampGhost()
	local model = Instance.new("Model")
	model.Name = "WarEverBlueprintGhost"

	for i = 1, #bp.Parts do
		local spec = bp.Parts[i]
		local part: Part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 0.45
		part.Size = BuildCatalog.DataToVec3(spec.Size)

		local matDef = MaterialCatalog.TryGet(spec.MaterialId)
		if matDef ~= nil then
			part.Material = matDef.RobloxMaterial
		end
		part.Color = COLOR_VALID
		part.Parent = model
		table.insert(stampGhostParts, { Part = part, Spec = spec })
	end

	model.Parent = Workspace
	stampGhostModel = model
end

local function hideAll3DPreviews()
	placeGhostPart.Parent = nil
	activeHighlight.Enabled = false
	activeHighlight.Adornee = nil
	destroyStampGhost()
	lastPlacePos = nil
	lastPlaceInRange = false
	hoveredDemolishPart = nil
	hoveredSaveAssembly = nil
	lastStampAnchor = nil
	lastStampInRange = false
end

-- UI Construction
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "WarEverBuildUI"
screenGui.ResetOnSpawn = false
screenGui.DisplayOrder = 10
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

local function addCorner(parent: GuiObject, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

local function addStroke(parent: GuiObject, color: Color3, thickness: number)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
end

-- Build Feedback Toast (above Build Dock, never blocks world clicks)
local buildToastLabel = Instance.new("TextLabel")
buildToastLabel.Name = "BuildFeedbackToast"
buildToastLabel.Size = UDim2.fromOffset(460, 32)
buildToastLabel.AnchorPoint = Vector2.new(0.5, 1)
buildToastLabel.Position = UDim2.new(0.5, 0, 1, -134)
buildToastLabel.BackgroundColor3 = COLOR_BG_DARK
buildToastLabel.BackgroundTransparency = 0.1
buildToastLabel.TextColor3 = COLOR_TEXT
buildToastLabel.Font = Enum.Font.GothamBold
buildToastLabel.TextSize = 13
buildToastLabel.Text = ""
buildToastLabel.Active = false
buildToastLabel.Visible = false
buildToastLabel.ZIndex = 20
buildToastLabel.Parent = screenGui
addCorner(buildToastLabel, 8)
local buildToastStroke = Instance.new("UIStroke")
buildToastStroke.Color = COLOR_INVALID
buildToastStroke.Thickness = 1.5
buildToastStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
buildToastStroke.Parent = buildToastLabel

local function showBuildToast(message: string, isError: boolean)
	toastSeq += 1
	local seq = toastSeq
	buildToastLabel.Text = message
	buildToastLabel.TextColor3 = if isError then Color3.fromRGB(255, 175, 175) else Color3.fromRGB(165, 245, 190)
	buildToastStroke.Color = if isError then COLOR_INVALID else COLOR_VALID
	buildToastLabel.Visible = true
	task.delay(2.8, function()
		if toastSeq == seq then
			buildToastLabel.Visible = false
		end
	end)
end

local function handleActionResult(actionName: string, ok: boolean, res: unknown, showSuccessToast: boolean)
	if not ok then
		warn(string.format("[War-Ever] %s invoke error: %s", actionName, tostring(res)))
		showBuildToast(actionName .. " failed (see Output).", true)
		return
	end
	if typeof(res) ~= "table" then
		warn(string.format("[War-Ever] %s returned unexpected response: %s", actionName, tostring(res)))
		showBuildToast(actionName .. " returned invalid response.", true)
		return
	end
	local tbl = res :: { [unknown]: unknown }
	local success = tbl["Success"]
	local message = tbl["Message"]
	local msgText = if typeof(message) == "string" and #message > 0 then message else ""
	if success == false then
		local displayMsg = if #msgText > 0 then msgText else (actionName .. " rejected.")
		showBuildToast(displayMsg, true)
	elseif success == true and showSuccessToast and #msgText > 0 then
		showBuildToast(msgText, false)
	end
end

-- Bottom-Right Build Toggle Button
local toggleBuildBtn = Instance.new("TextButton")
toggleBuildBtn.Name = "ToggleBuildButton"
toggleBuildBtn.Size = UDim2.fromOffset(132, 40)
toggleBuildBtn.Position = UDim2.new(1, -148, 1, -56)
toggleBuildBtn.BackgroundColor3 = COLOR_BG_DARK
toggleBuildBtn.TextColor3 = COLOR_TEXT
toggleBuildBtn.Font = Enum.Font.GothamBold
toggleBuildBtn.TextSize = 14
toggleBuildBtn.Text = "[B] Build"
toggleBuildBtn.Parent = screenGui
addCorner(toggleBuildBtn, 8)
addStroke(toggleBuildBtn, COLOR_ACCENT, 1.5)

-- Bottom-Center Build Dock (760px wide)
local dockFrame = Instance.new("Frame")
dockFrame.Name = "BuildDock"
dockFrame.Size = UDim2.fromOffset(760, 114)
dockFrame.AnchorPoint = Vector2.new(0.5, 1)
dockFrame.Position = UDim2.new(0.5, 0, 1, -14)
dockFrame.BackgroundColor3 = COLOR_BG_DARK
dockFrame.BackgroundTransparency = 0.08
dockFrame.Visible = false
dockFrame.Parent = screenGui
addCorner(dockFrame, 10)
addStroke(dockFrame, Color3.fromRGB(64, 72, 92), 1.5)

-- Dock Top Bar
local topBar = Instance.new("Frame")
topBar.Name = "TopBar"
topBar.Size = UDim2.new(1, -16, 0, 30)
topBar.Position = UDim2.fromOffset(8, 6)
topBar.BackgroundTransparency = 1
topBar.Parent = dockFrame

local modeBtnRow = Instance.new("Frame")
modeBtnRow.Size = UDim2.new(0, 440, 1, 0)
modeBtnRow.BackgroundTransparency = 1
modeBtnRow.Parent = topBar

local modeLayout = Instance.new("UIListLayout")
modeLayout.FillDirection = Enum.FillDirection.Horizontal
modeLayout.Padding = UDim.new(0, 6)
modeLayout.VerticalAlignment = Enum.VerticalAlignment.Center
modeLayout.Parent = modeBtnRow

local function createModeButton(name: string, label: string, width: number): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Size = UDim2.fromOffset(width, 26)
	btn.BackgroundColor3 = COLOR_BG_BTN
	btn.TextColor3 = COLOR_TEXT
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 12
	btn.Text = label
	btn.Parent = modeBtnRow
	addCorner(btn, 6)
	return btn
end

local placeModeBtn = createModeButton("PlaceModeBtn", "Place", 76)
local demolishModeBtn = createModeButton("DemolishModeBtn", "[V] Demolish", 104)
local saveBPModeBtn = createModeButton("SaveBPModeBtn", "[C] Save BP", 96)
local blueprintsDrawerBtn = createModeButton("BlueprintsDrawerBtn", "[N] Blueprints", 112)

local controlsReadout = Instance.new("TextLabel")
controlsReadout.Name = "ControlsReadout"
controlsReadout.Size = UDim2.new(0, 300, 1, 0)
controlsReadout.Position = UDim2.new(1, -300, 0, 0)
controlsReadout.BackgroundTransparency = 1
controlsReadout.TextColor3 = COLOR_MUTED
controlsReadout.Font = Enum.Font.GothamMedium
controlsReadout.TextSize = 12
controlsReadout.TextXAlignment = Enum.TextXAlignment.Right
controlsReadout.Text = "Yaw: 0° (R / Shift+R)  |  Grid: 2s (G)"
controlsReadout.Parent = topBar

-- Dock Selector Container (Place Mode)
local placeSelectorsFrame = Instance.new("Frame")
placeSelectorsFrame.Name = "PlaceSelectors"
placeSelectorsFrame.Size = UDim2.new(1, -16, 0, 68)
placeSelectorsFrame.Position = UDim2.fromOffset(8, 40)
placeSelectorsFrame.BackgroundTransparency = 1
placeSelectorsFrame.Parent = dockFrame

local compRow = Instance.new("Frame")
compRow.Name = "ComponentRow"
compRow.Size = UDim2.new(1, 0, 0, 30)
compRow.BackgroundTransparency = 1
compRow.Parent = placeSelectorsFrame

local compLayout = Instance.new("UIListLayout")
compLayout.FillDirection = Enum.FillDirection.Horizontal
compLayout.Padding = UDim.new(0, 6)
compLayout.VerticalAlignment = Enum.VerticalAlignment.Center
compLayout.Parent = compRow

local matRow = Instance.new("Frame")
matRow.Name = "MaterialRow"
matRow.Size = UDim2.new(1, 0, 0, 30)
matRow.Position = UDim2.fromOffset(0, 34)
matRow.BackgroundTransparency = 1
matRow.Parent = placeSelectorsFrame

local matLayout = Instance.new("UIListLayout")
matLayout.FillDirection = Enum.FillDirection.Horizontal
matLayout.Padding = UDim.new(0, 6)
matLayout.VerticalAlignment = Enum.VerticalAlignment.Center
matLayout.Parent = matRow

-- Mode Hint Label (Demolish / SaveBP / StampBP)
local modeHintLabel = Instance.new("TextLabel")
modeHintLabel.Name = "ModeHintLabel"
modeHintLabel.Size = UDim2.new(1, -16, 0, 64)
modeHintLabel.Position = UDim2.fromOffset(8, 42)
modeHintLabel.BackgroundTransparency = 1
modeHintLabel.TextColor3 = COLOR_TEXT
modeHintLabel.Font = Enum.Font.GothamMedium
modeHintLabel.TextSize = 13
modeHintLabel.TextWrapped = true
modeHintLabel.Visible = false
modeHintLabel.Parent = dockFrame

-- Slide-Up Blueprints Drawer
local bpDrawerFrame = Instance.new("Frame")
bpDrawerFrame.Name = "BlueprintsDrawer"
bpDrawerFrame.Size = UDim2.fromOffset(440, 260)
bpDrawerFrame.AnchorPoint = Vector2.new(0.5, 1)
bpDrawerFrame.Position = UDim2.new(0.5, 0, 1, -138)
bpDrawerFrame.BackgroundColor3 = COLOR_BG_DARK
bpDrawerFrame.BackgroundTransparency = 0.06
bpDrawerFrame.Visible = false
bpDrawerFrame.Parent = screenGui
addCorner(bpDrawerFrame, 10)
addStroke(bpDrawerFrame, COLOR_ACCENT, 1.5)

local bpDrawerHeader = Instance.new("TextLabel")
bpDrawerHeader.Size = UDim2.new(1, -48, 0, 32)
bpDrawerHeader.Position = UDim2.fromOffset(12, 4)
bpDrawerHeader.BackgroundTransparency = 1
bpDrawerHeader.TextColor3 = COLOR_TEXT
bpDrawerHeader.Font = Enum.Font.GothamBold
bpDrawerHeader.TextSize = 14
bpDrawerHeader.TextXAlignment = Enum.TextXAlignment.Left
bpDrawerHeader.Text = "Saved Blueprints (0/12)"
bpDrawerHeader.Parent = bpDrawerFrame

local bpDrawerCloseBtn = Instance.new("TextButton")
bpDrawerCloseBtn.Size = UDim2.fromOffset(26, 26)
bpDrawerCloseBtn.Position = UDim2.new(1, -34, 0, 7)
bpDrawerCloseBtn.BackgroundColor3 = COLOR_BG_BTN
bpDrawerCloseBtn.TextColor3 = COLOR_TEXT
bpDrawerCloseBtn.Font = Enum.Font.GothamBold
bpDrawerCloseBtn.TextSize = 13
bpDrawerCloseBtn.Text = "X"
bpDrawerCloseBtn.Parent = bpDrawerFrame
addCorner(bpDrawerCloseBtn, 6)

local bpScroll = Instance.new("ScrollingFrame")
bpScroll.Name = "BlueprintList"
bpScroll.Size = UDim2.new(1, -16, 1, -44)
bpScroll.Position = UDim2.fromOffset(8, 38)
bpScroll.BackgroundTransparency = 1
bpScroll.BorderSizePixel = 0
bpScroll.ScrollBarThickness = 5
bpScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
bpScroll.CanvasSize = UDim2.fromOffset(0, 0)
bpScroll.Parent = bpDrawerFrame

local bpScrollLayout = Instance.new("UIListLayout")
bpScrollLayout.Padding = UDim.new(0, 6)
bpScrollLayout.Parent = bpScroll

-- Save Blueprint Inline Popup
local savePopupFrame = Instance.new("Frame")
savePopupFrame.Name = "SaveBlueprintPopup"
savePopupFrame.Size = UDim2.fromOffset(340, 140)
savePopupFrame.AnchorPoint = Vector2.new(0.5, 0.5)
savePopupFrame.Position = UDim2.new(0.5, 0, 0.5, 0)
savePopupFrame.BackgroundColor3 = COLOR_BG_DARK
savePopupFrame.Active = true
savePopupFrame.ZIndex = 30
savePopupFrame.Visible = false
savePopupFrame.Parent = screenGui
addCorner(savePopupFrame, 10)
addStroke(savePopupFrame, COLOR_SAVE_HIGHLIGHT, 2)

local savePopupTitle = Instance.new("TextLabel")
savePopupTitle.Size = UDim2.new(1, -24, 0, 26)
savePopupTitle.Position = UDim2.fromOffset(12, 10)
savePopupTitle.BackgroundTransparency = 1
savePopupTitle.TextColor3 = COLOR_TEXT
savePopupTitle.Font = Enum.Font.GothamBold
savePopupTitle.TextSize = 15
savePopupTitle.TextXAlignment = Enum.TextXAlignment.Left
savePopupTitle.Text = "Save Assembly as Blueprint"
savePopupTitle.ZIndex = 31
savePopupTitle.Parent = savePopupFrame

local saveNameInput = Instance.new("TextBox")
saveNameInput.Name = "BlueprintNameInput"
saveNameInput.Size = UDim2.new(1, -24, 0, 34)
saveNameInput.Position = UDim2.fromOffset(12, 46)
saveNameInput.BackgroundColor3 = COLOR_BG_PANEL
saveNameInput.TextColor3 = COLOR_TEXT
saveNameInput.PlaceholderColor3 = COLOR_MUTED
saveNameInput.Font = Enum.Font.GothamMedium
saveNameInput.TextSize = 14
saveNameInput.PlaceholderText = "Enter blueprint name (max 28 chars)..."
saveNameInput.ClearTextOnFocus = false
saveNameInput.Text = ""
saveNameInput.ZIndex = 31
saveNameInput.Parent = savePopupFrame
addCorner(saveNameInput, 6)
addStroke(saveNameInput, Color3.fromRGB(78, 88, 110), 1)

local saveConfirmBtn = Instance.new("TextButton")
saveConfirmBtn.Size = UDim2.fromOffset(150, 32)
saveConfirmBtn.Position = UDim2.fromOffset(12, 94)
saveConfirmBtn.BackgroundColor3 = COLOR_ACCENT
saveConfirmBtn.TextColor3 = COLOR_TEXT
saveConfirmBtn.Font = Enum.Font.GothamBold
saveConfirmBtn.TextSize = 13
saveConfirmBtn.Text = "Save Blueprint"
saveConfirmBtn.Active = true
saveConfirmBtn.ZIndex = 31
saveConfirmBtn.Parent = savePopupFrame
addCorner(saveConfirmBtn, 6)

local saveCancelBtn = Instance.new("TextButton")
saveCancelBtn.Size = UDim2.fromOffset(150, 32)
saveCancelBtn.Position = UDim2.new(1, -162, 0, 94)
saveCancelBtn.BackgroundColor3 = COLOR_BG_BTN
saveCancelBtn.TextColor3 = COLOR_TEXT
saveCancelBtn.Font = Enum.Font.GothamBold
saveCancelBtn.TextSize = 13
saveCancelBtn.Text = "Cancel"
saveCancelBtn.Active = true
saveCancelBtn.ZIndex = 31
saveCancelBtn.Parent = savePopupFrame
addCorner(saveCancelBtn, 6)

-- UI Refresh Functions
local componentButtons: { [Types.ComponentId]: TextButton } = {}
local rebuildMaterialPills: () -> ()
local refreshDockVisuals: () -> ()
local rebuildBlueprintListUI: () -> ()

local function ensureValidSelectedMaterial()
	if BuildCatalog.IsMaterialAllowedForComponent(selectedComponent, selectedMaterial) then
		return
	end
	selectedMaterial = getFirstAllowedMaterial(selectedComponent)
end

local function refreshGhostAppearance()
	local compDef = ComponentCatalog.TryGet(selectedComponent)
	if compDef ~= nil then
		placeGhostPart.Size = compDef.Size
	end
	local matDef = MaterialCatalog.TryGet(selectedMaterial)
	if matDef ~= nil then
		placeGhostPart.Material = matDef.RobloxMaterial
	end
end

local function setBuildSubMode(newMode: BuildMode)
	activeMode = newMode
	hideAll3DPreviews()
	if newMode ~= "SaveBP" then
		savePopupFrame.Visible = false
		pendingSaveAssemblyId = nil
	end
	if newMode == "StampBP" then
		local bp = selectedBlueprint
		if bp ~= nil then
			buildStampGhost(bp)
		else
			activeMode = "Place"
		end
	end
	refreshDockVisuals()
end

local function setDrawerOpen(open: boolean)
	isDrawerOpen = open
	bpDrawerFrame.Visible = isBuildMode and isDrawerOpen
	refreshDockVisuals()
end

local function refreshBlueprintsFromServer()
	task.spawn(function()
		local ok, res = pcall(function()
			return listBlueprintsRemote:InvokeServer()
		end)
		if ok then
			savedBlueprints = parseBlueprintList(res)
			rebuildBlueprintListUI()
		end
	end)
end

rebuildMaterialPills = function()
	for _, child in ipairs(matRow:GetChildren()) do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end

	ensureValidSelectedMaterial()

	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		if BuildCatalog.IsMaterialAllowedForComponent(selectedComponent, matId) then
			local matDef = MaterialCatalog.TryGet(matId)
			local displayName = if matDef ~= nil then matDef.DisplayName else matId
			local owned = getMaterialCount(matId)
			local isSelected = (matId == selectedMaterial)
			local canAfford = canAffordPair(selectedComponent, matId)

			local btn = Instance.new("TextButton")
			btn.Name = "Mat_" .. matId
			btn.Size = UDim2.fromOffset(136, 26)
			btn.BackgroundColor3 = if isSelected then COLOR_ACCENT else COLOR_BG_PANEL
			btn.TextColor3 = if canAfford then COLOR_TEXT else COLOR_MUTED
			btn.Font = if isSelected then Enum.Font.GothamBold else Enum.Font.GothamMedium
			btn.TextSize = 11
			btn.Text = string.format("%s (%d)", displayName, owned)
			btn.Parent = matRow
			addCorner(btn, 6)

			btn.MouseButton1Click:Connect(function()
				selectedMaterial = matId
				refreshGhostAppearance()
				rebuildMaterialPills()
			end)
		end
	end
end

rebuildBlueprintListUI = function()
	for _, child in ipairs(bpScroll:GetChildren()) do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end

	bpDrawerHeader.Text = string.format("Saved Blueprints (%d/12)", #savedBlueprints)

	if #savedBlueprints == 0 then
		local emptyLabel = Instance.new("TextLabel")
		emptyLabel.Size = UDim2.new(1, 0, 0, 60)
		emptyLabel.BackgroundTransparency = 1
		emptyLabel.TextColor3 = COLOR_MUTED
		emptyLabel.Font = Enum.Font.GothamMedium
		emptyLabel.TextSize = 13
		emptyLabel.TextWrapped = true
		emptyLabel.Text = "No blueprints saved yet. Press [C] Save BP and click one of your structures."
		emptyLabel.Parent = bpScroll
		return
	end

	for i = 1, #savedBlueprints do
		local bp = savedBlueprints[i]
		local row = Instance.new("Frame")
		row.Name = "BP_" .. bp.BlueprintId
		row.Size = UDim2.new(1, -6, 0, 52)
		row.BackgroundColor3 = COLOR_BG_PANEL
		row.Parent = bpScroll
		addCorner(row, 6)

		local isActive = (selectedBlueprint ~= nil and selectedBlueprint.BlueprintId == bp.BlueprintId and activeMode == "StampBP")
		if isActive then
			addStroke(row, COLOR_ACCENT, 1.5)
		end

		local titleLabel = Instance.new("TextLabel")
		titleLabel.Size = UDim2.new(1, -124, 0, 22)
		titleLabel.Position = UDim2.fromOffset(10, 4)
		titleLabel.BackgroundTransparency = 1
		titleLabel.TextColor3 = COLOR_TEXT
		titleLabel.Font = Enum.Font.GothamBold
		titleLabel.TextSize = 13
		titleLabel.TextXAlignment = Enum.TextXAlignment.Left
		titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
		titleLabel.Text = string.format("%s (%d parts)", bp.Name, bp.PartCount)
		titleLabel.Parent = row

		local affordable = canAffordBlueprint(bp)
		local costLabel = Instance.new("TextLabel")
		costLabel.Size = UDim2.new(1, -124, 0, 20)
		costLabel.Position = UDim2.fromOffset(10, 26)
		costLabel.BackgroundTransparency = 1
		costLabel.TextColor3 = if affordable then COLOR_MUTED else COLOR_INVALID
		costLabel.Font = Enum.Font.Gotham
		costLabel.TextSize = 11
		costLabel.TextXAlignment = Enum.TextXAlignment.Left
		costLabel.TextTruncate = Enum.TextTruncate.AtEnd
		costLabel.Text = formatBlueprintCost(bp)
		costLabel.Parent = row

		local stampBtn = Instance.new("TextButton")
		stampBtn.Size = UDim2.fromOffset(66, 30)
		stampBtn.Position = UDim2.new(1, -108, 0.5, -15)
		stampBtn.BackgroundColor3 = COLOR_ACCENT
		stampBtn.TextColor3 = COLOR_TEXT
		stampBtn.Font = Enum.Font.GothamBold
		stampBtn.TextSize = 12
		stampBtn.Text = "Stamp"
		stampBtn.Parent = row
		addCorner(stampBtn, 6)

		stampBtn.MouseButton1Click:Connect(function()
			selectedBlueprint = bp
			setDrawerOpen(false)
			setBuildSubMode("StampBP")
		end)

		local delBtn = Instance.new("TextButton")
		delBtn.Size = UDim2.fromOffset(30, 30)
		delBtn.Position = UDim2.new(1, -36, 0.5, -15)
		delBtn.BackgroundColor3 = Color3.fromRGB(160, 48, 48)
		delBtn.TextColor3 = COLOR_TEXT
		delBtn.Font = Enum.Font.GothamBold
		delBtn.TextSize = 12
		delBtn.Text = "X"
		delBtn.Parent = row
		addCorner(delBtn, 6)

		delBtn.MouseButton1Click:Connect(function()
			if isRequestPending then
				return
			end
			isRequestPending = true
			task.spawn(function()
				local ok, res = pcall(function()
					return deleteBlueprintRemote:InvokeServer(bp.BlueprintId)
				end)
				isRequestPending = false
				handleActionResult("DeleteBlueprint", ok, res, true)
				if ok then
					if selectedBlueprint ~= nil and selectedBlueprint.BlueprintId == bp.BlueprintId then
						selectedBlueprint = nil
						if activeMode == "StampBP" then
							setBuildSubMode("Place")
						end
					end
					refreshBlueprintsFromServer()
				end
			end)
		end)
	end
end

refreshDockVisuals = function()
	toggleBuildBtn.Text = if isBuildMode then "[B] Exit Build" else "[B] Build"
	toggleBuildBtn.BackgroundColor3 = if isBuildMode then COLOR_ACCENT else COLOR_BG_DARK
	dockFrame.Visible = isBuildMode
	bpDrawerFrame.Visible = isBuildMode and isDrawerOpen

	placeModeBtn.BackgroundColor3 = if activeMode == "Place" then COLOR_ACCENT else COLOR_BG_BTN
	demolishModeBtn.BackgroundColor3 = if activeMode == "Demolish" then Color3.fromRGB(190, 56, 56) else COLOR_BG_BTN
	saveBPModeBtn.BackgroundColor3 = if activeMode == "SaveBP" then Color3.fromRGB(0, 145, 185) else COLOR_BG_BTN
	blueprintsDrawerBtn.BackgroundColor3 = if (isDrawerOpen or activeMode == "StampBP") then COLOR_ACCENT else COLOR_BG_BTN

	controlsReadout.Text = string.format("Yaw: %d° (R / Shift+R)  |  Grid: %gs (G)", yawDegrees, getGridSnapSize())

	for i = 1, #BuildCatalog.ComponentOrder do
		local compId: Types.ComponentId = BuildCatalog.ComponentOrder[i]
		local btn: TextButton? = componentButtons[compId]
		if btn ~= nil then
			btn.BackgroundColor3 = if compId == selectedComponent then COLOR_ACCENT else COLOR_BG_PANEL
		end
	end

	if activeMode == "Place" then
		placeSelectorsFrame.Visible = true
		modeHintLabel.Visible = false
	else
		placeSelectorsFrame.Visible = false
		modeHintLabel.Visible = true
		if activeMode == "Demolish" then
			modeHintLabel.Text = "Demolish Mode: Hover any of your placed parts and Left-Click to demolish (75% material refund)."
		elseif activeMode == "SaveBP" then
			modeHintLabel.Text = "Save Blueprint Mode: Hover one of your structures (highlighted cyan) and Left-Click to save it."
		elseif activeMode == "StampBP" then
			local bp = selectedBlueprint
			if bp ~= nil then
				modeHintLabel.Text = string.format(
					"Stamping \"%s\" (%d parts) — Cost: %s  |  Left-Click to stamp, R/Shift+R to rotate.",
					bp.Name,
					bp.PartCount,
					formatBlueprintCost(bp)
				)
			else
				modeHintLabel.Text = "Select a blueprint from [N] Blueprints to stamp."
			end
		end
	end
end

-- Build Component Pills Once
for i = 1, #BuildCatalog.ComponentOrder do
	local compId: Types.ComponentId = BuildCatalog.ComponentOrder[i]
	local compDef = ComponentCatalog.TryGet(compId)
	local label = if compDef ~= nil then compDef.DisplayName else compId
	local sampleMat: Types.MaterialId = getFirstAllowedMaterial(compId)
	local cost = getTotalCostForPair(compId, sampleMat)

	local btn = Instance.new("TextButton")
	btn.Name = "Comp_" .. compId
	btn.Size = UDim2.fromOffset(142, 26)
	btn.BackgroundColor3 = COLOR_BG_PANEL
	btn.TextColor3 = COLOR_TEXT
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 12
	btn.Text = string.format("%s (%d)", label, cost)
	btn.Parent = compRow
	addCorner(btn, 6)

	componentButtons[compId] = btn
	btn.MouseButton1Click:Connect(function()
		selectedComponent = compId
		setBuildSubMode("Place")
		refreshGhostAppearance()
		rebuildMaterialPills()
		refreshDockVisuals()
	end)
end

-- Toggle Build Mode
local function setBuildMode(enabled: boolean)
	isBuildMode = enabled
	if not enabled then
		isDrawerOpen = false
		savePopupFrame.Visible = false
		pendingSaveAssemblyId = nil
		hideAll3DPreviews()
	else
		refreshGhostAppearance()
		rebuildMaterialPills()
		refreshBlueprintsFromServer()
		if activeMode == "StampBP" and selectedBlueprint ~= nil then
			buildStampGhost(selectedBlueprint)
		end
	end
	refreshDockVisuals()
end

-- Button Connections
toggleBuildBtn.MouseButton1Click:Connect(function()
	setBuildMode(not isBuildMode)
end)

placeModeBtn.MouseButton1Click:Connect(function()
	setBuildSubMode("Place")
end)

demolishModeBtn.MouseButton1Click:Connect(function()
	setBuildSubMode(if activeMode == "Demolish" then "Place" else "Demolish")
end)

saveBPModeBtn.MouseButton1Click:Connect(function()
	setBuildSubMode(if activeMode == "SaveBP" then "Place" else "SaveBP")
end)

blueprintsDrawerBtn.MouseButton1Click:Connect(function()
	local nextOpen = not isDrawerOpen
	setDrawerOpen(nextOpen)
	if nextOpen then
		refreshBlueprintsFromServer()
	end
end)

bpDrawerCloseBtn.MouseButton1Click:Connect(function()
	setDrawerOpen(false)
end)

saveCancelBtn.MouseButton1Down:Connect(function()
	savePopupFrame.Visible = false
	pendingSaveAssemblyId = nil
end)

local function submitSaveBlueprint()
	local asmId = pendingSaveAssemblyId
	if asmId == nil or isRequestPending then
		return
	end
	local enteredName = saveNameInput.Text
	savePopupFrame.Visible = false
	isRequestPending = true

	task.spawn(function()
		local ok, res = pcall(function()
			return saveBlueprintRemote:InvokeServer(asmId, enteredName)
		end)
		pendingSaveAssemblyId = nil
		isRequestPending = false
		handleActionResult("SaveBlueprint", ok, res, true)
		if ok and typeof(res) == "table" then
			local tbl = res :: { [unknown]: unknown }
			if tbl["Success"] == true then
				refreshBlueprintsFromServer()
			end
		end
	end)
end

saveConfirmBtn.MouseButton1Down:Connect(function()
	submitSaveBlueprint()
end)

saveNameInput.FocusLost:Connect(function(enterPressed: boolean)
	if enterPressed and savePopupFrame.Visible then
		submitSaveBlueprint()
	end
end)

-- Mouse Raycast Helper
local function raycastFromMouse(includeList: { Instance }): RaycastResult?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local mousePos = UserInputService:GetMouseLocation()
	local unitRay = camera:ViewportPointToRay(mousePos.X, mousePos.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = includeList
	params.IgnoreWater = true
	return Workspace:Raycast(unitRay.Origin, unitRay.Direction * 250, params)
end

local function getPlacementSurfaceTargets(): { Instance }
	local targets: { Instance } = { kingdomWorldFolder, assembliesFolder, Workspace.Terrain }
	local baseplate = Workspace:FindFirstChild("Baseplate")
	if baseplate ~= nil then
		table.insert(targets, baseplate)
	end
	return targets
end

-- Per-Frame 3D Preview Loop
RunService.RenderStepped:Connect(function()
	if not isBuildMode or savePopupFrame.Visible then
		if placeGhostPart.Parent ~= nil then
			placeGhostPart.Parent = nil
		end
		if activeHighlight.Enabled then
			activeHighlight.Enabled = false
		end
		return
	end

	local rootPos = getCharacterRootPosition()

	if activeMode == "Place" then
		activeHighlight.Enabled = false
		local hit = raycastFromMouse(getPlacementSurfaceTargets())
		if hit == nil then
			placeGhostPart.Parent = nil
			lastPlacePos = nil
			lastPlaceInRange = false
			return
		end

		local compDef = ComponentCatalog.TryGet(selectedComponent)
		local size = if compDef ~= nil then compDef.Size else Vector3.new(4, 4, 4)
		local normalOffset = BuildCatalog.GetNormalHalfExtent(size, yawDegrees, hit.Normal)
		local rawPos = hit.Position + hit.Normal * normalOffset
		local snappedPos = snapPlacementPosition(rawPos, hit.Normal, getGridSnapSize())

		local inRange = rootPos ~= nil and (snappedPos - rootPos).Magnitude <= BuildCatalog.MaxPlaceDistance
		local valid = inRange and canAffordSingle()

		placeGhostPart.Size = size
		placeGhostPart.CFrame = CFrame.new(snappedPos) * CFrame.Angles(0, math.rad(yawDegrees), 0)
		local tint = if valid then COLOR_VALID else COLOR_INVALID
		placeGhostPart.Color = tint
		placeGhostBox.Color3 = tint
		placeGhostBox.SurfaceColor3 = tint
		if placeGhostPart.Parent == nil then
			placeGhostPart.Parent = Workspace
		end

		lastPlacePos = snappedPos
		lastPlaceInRange = inRange
	elseif activeMode == "Demolish" then
		placeGhostPart.Parent = nil
		local hit = raycastFromMouse({ assembliesFolder })
		if hit ~= nil and hit.Instance:IsA("BasePart") then
			local part = hit.Instance
			local inRange = rootPos ~= nil and (part.Position - rootPos).Magnitude <= BuildCatalog.MaxDemolishDistance
			if inRange then
				hoveredDemolishPart = part
				activeHighlight.Adornee = part
				activeHighlight.FillColor = COLOR_INVALID
				activeHighlight.OutlineColor = COLOR_INVALID
				activeHighlight.Enabled = true
				return
			end
		end
		hoveredDemolishPart = nil
		activeHighlight.Enabled = false
	elseif activeMode == "SaveBP" then
		placeGhostPart.Parent = nil
		local hit = raycastFromMouse({ assembliesFolder })
		if hit ~= nil then
			local asmModel = findAssemblyModelForPart(hit.Instance)
			if asmModel ~= nil then
				hoveredSaveAssembly = asmModel
				activeHighlight.Adornee = asmModel
				activeHighlight.FillColor = COLOR_SAVE_HIGHLIGHT
				activeHighlight.OutlineColor = COLOR_SAVE_HIGHLIGHT
				activeHighlight.Enabled = true
				return
			end
		end
		hoveredSaveAssembly = nil
		activeHighlight.Enabled = false
	elseif activeMode == "StampBP" then
		placeGhostPart.Parent = nil
		activeHighlight.Enabled = false
		local bp = selectedBlueprint
		if bp == nil then
			destroyStampGhost()
			return
		end
		if stampGhostModel == nil then
			buildStampGhost(bp)
		end

		local hit = raycastFromMouse(getPlacementSurfaceTargets())
		if hit == nil then
			lastStampAnchor = nil
			lastStampInRange = false
			if stampGhostModel ~= nil then
				stampGhostModel.Parent = nil
			end
			return
		end

		local snapped = BuildCatalog.SnapPosition(hit.Position, getGridSnapSize())
		local anchorPos = Vector3.new(snapped.X, hit.Position.Y, snapped.Z)
		local inRange = rootPos ~= nil and (anchorPos - rootPos).Magnitude <= BuildCatalog.MaxPlaceDistance
		local valid = inRange and canAffordBlueprint(bp)
		local tint = if valid then COLOR_VALID else COLOR_INVALID
		local yawCF = CFrame.Angles(0, math.rad(yawDegrees), 0)

		for i = 1, #stampGhostParts do
			local entry = stampGhostParts[i]
			local relPos = BuildCatalog.DataToVec3(entry.Spec.RelPos)
			local relRot = BuildCatalog.DataToVec3(entry.Spec.RelRot)
			local worldPos = anchorPos + yawCF:VectorToWorldSpace(relPos)
			local partRot = yawCF * CFrame.Angles(math.rad(relRot.X), math.rad(relRot.Y), math.rad(relRot.Z))
			entry.Part.CFrame = CFrame.new(worldPos) * partRot
			entry.Part.Color = tint
		end

		if stampGhostModel ~= nil and stampGhostModel.Parent == nil then
			stampGhostModel.Parent = Workspace
		end
		lastStampAnchor = anchorPos
		lastStampInRange = inRange
	end
end)

-- Input Handling
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end

	if input.KeyCode == Enum.KeyCode.B then
		setBuildMode(not isBuildMode)
		return
	end

	if not isBuildMode then
		return
	end

	if input.KeyCode == Enum.KeyCode.Escape then
		if savePopupFrame.Visible then
			savePopupFrame.Visible = false
			pendingSaveAssemblyId = nil
		elseif isDrawerOpen then
			setDrawerOpen(false)
		else
			setBuildMode(false)
		end
		return
	end

	if savePopupFrame.Visible then
		return
	end

	if input.KeyCode == Enum.KeyCode.R then
		local shiftHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
		local step = if shiftHeld then 90 else YAW_STEP_DEGREES
		yawDegrees = BuildCatalog.NormalizeYaw(yawDegrees + step)
		refreshDockVisuals()
	elseif input.KeyCode == Enum.KeyCode.G then
		gridSnapIndex = (gridSnapIndex % #BuildCatalog.GridSnapPresets) + 1
		refreshDockVisuals()
	elseif input.KeyCode == Enum.KeyCode.V then
		setBuildSubMode(if activeMode == "Demolish" then "Place" else "Demolish")
	elseif input.KeyCode == Enum.KeyCode.C then
		setBuildSubMode(if activeMode == "SaveBP" then "Place" else "SaveBP")
	elseif input.KeyCode == Enum.KeyCode.N then
		local nextOpen = not isDrawerOpen
		setDrawerOpen(nextOpen)
		if nextOpen then
			refreshBlueprintsFromServer()
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		if isRequestPending then
			return
		end

		if activeMode == "Place" then
			local targetPos = lastPlacePos
			if targetPos == nil then
				showBuildToast("Aim at the ground or a structure to place.", true)
				return
			end
			if not lastPlaceInRange then
				showBuildToast("Too far away to place (max 40 studs).", true)
				return
			end
			if not canAffordSingle() then
				showBuildToast("Not enough " .. selectedMaterial .. " to place " .. selectedComponent .. ".", true)
				return
			end
			isRequestPending = true
			task.spawn(function()
				local ok, res = pcall(function()
					return placePartRemote:InvokeServer({
						ComponentId = selectedComponent,
						MaterialId = selectedMaterial,
						WorldPos = BuildCatalog.Vec3ToData(targetPos),
						RotY = yawDegrees,
					})
				end)
				isRequestPending = false
				handleActionResult("PlacePart", ok, res, false)
			end)
		elseif activeMode == "Demolish" then
			local part = hoveredDemolishPart
			if part == nil then
				return
			end
			local partIdAttr = part:GetAttribute("PartId")
			if typeof(partIdAttr) ~= "string" then
				return
			end
			isRequestPending = true
			task.spawn(function()
				local ok, res = pcall(function()
					return demolishPartRemote:InvokeServer(partIdAttr)
				end)
				isRequestPending = false
				handleActionResult("DemolishPart", ok, res, true)
			end)
		elseif activeMode == "SaveBP" then
			local asmModel = hoveredSaveAssembly
			if asmModel == nil then
				showBuildToast("Hover one of your structures to save it as a blueprint.", true)
				return
			end
			local asmAttr = asmModel:GetAttribute("AssemblyId")
			pendingSaveAssemblyId = if typeof(asmAttr) == "string" and #asmAttr > 0 then asmAttr else asmModel.Name
			saveNameInput.Text = ""
			savePopupFrame.Visible = true
			saveNameInput:CaptureFocus()
		elseif activeMode == "StampBP" then
			local bp = selectedBlueprint
			local anchorPos = lastStampAnchor
			if bp == nil then
				return
			end
			if anchorPos == nil then
				showBuildToast("Aim at the ground to stamp this blueprint.", true)
				return
			end
			if not lastStampInRange then
				showBuildToast("Too far away to stamp (max 40 studs).", true)
				return
			end
			if not canAffordBlueprint(bp) then
				showBuildToast("Not enough materials to stamp \"" .. bp.Name .. "\".", true)
				return
			end
			isRequestPending = true
			task.spawn(function()
				local ok, res = pcall(function()
					return stampBlueprintRemote:InvokeServer({
						BlueprintId = bp.BlueprintId,
						AnchorPos = BuildCatalog.Vec3ToData(anchorPos),
						WorldPos = BuildCatalog.Vec3ToData(anchorPos),
						RotY = yawDegrees,
						Yaw = yawDegrees,
					})
				end)
				isRequestPending = false
				handleActionResult("StampBlueprint", ok, res, true)
			end)
		end
	end
end)

-- Remote Listeners
economyUpdatedRemote.OnClientEvent:Connect(function(snapshot: unknown)
	parseInventorySnapshot(snapshot)
	if isBuildMode then
		rebuildMaterialPills()
		if isDrawerOpen then
			rebuildBlueprintListUI()
		end
	end
end)

blueprintsUpdatedRemote.OnClientEvent:Connect(function(rawList: unknown)
	savedBlueprints = parseBlueprintList(rawList)
	rebuildBlueprintListUI()
end)

-- Initial Bootstrap
task.spawn(function()
	local ok, snapshot = pcall(function()
		return getEconomySnapshotRemote:InvokeServer()
	end)
	if ok then
		parseInventorySnapshot(snapshot)
	end
	rebuildMaterialPills()
	refreshGhostAppearance()
	refreshDockVisuals()
	refreshBlueprintsFromServer()
end)

print("[War-Ever] BuildController 0.4 active")