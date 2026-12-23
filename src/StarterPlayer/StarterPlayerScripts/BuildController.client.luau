--!strict
-- src/StarterPlayer/StarterPlayerScripts/BuildController.client.luau
-- Client-side 3D ghost preview, 15-degree surface-flush snapping, demolish highlight,
-- and procedural WarEverBuildUI for War-Ever (Prototype 0.3.1).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

-- Wait for Shared modules to replicate before static require() calls.
local sharedFolder: Instance? = ReplicatedStorage:WaitForChild("Shared", 15)
if sharedFolder == nil then
	error("[War-Ever][BuildController] Timed out waiting for ReplicatedStorage.Shared")
end
sharedFolder:WaitForChild("Types", 15)
sharedFolder:WaitForChild("MaterialCatalog", 15)
sharedFolder:WaitForChild("ComponentCatalog", 15)
sharedFolder:WaitForChild("BuildCatalog", 15)

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)

local localPlayer: Player? = Players.LocalPlayer
if localPlayer == nil then
	return
end

local playerGuiInst: Instance? = localPlayer:WaitForChild("PlayerGui", 15)
if playerGuiInst == nil or not playerGuiInst:IsA("PlayerGui") then
	error("[War-Ever][BuildController] Missing PlayerGui")
end
local playerGui: PlayerGui = playerGuiInst

local function waitForFolder(parent: Instance, folderName: string): Folder
	local inst: Instance? = parent:WaitForChild(folderName, 15)
	if inst == nil or not inst:IsA("Folder") then
		error(`[War-Ever][BuildController] Missing Folder '{folderName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteFunction(parent: Instance, remoteName: string): RemoteFunction
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteFunction") then
		error(`[War-Ever][BuildController] Missing RemoteFunction '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local remotesFolder = waitForFolder(ReplicatedStorage, "Remotes")
local assembliesFolder = waitForFolder(Workspace, "Assemblies")
local kingdomWorldFolder = waitForFolder(Workspace, "KingdomWorld")

local PlacePartRemote = waitForRemoteFunction(remotesFolder, "PlacePart")
local DemolishPartRemote = waitForRemoteFunction(remotesFolder, "DemolishPart")

local COMPONENT_ORDER: { Types.ComponentId } = BuildCatalog.ComponentOrder
local GRID_PRESETS: { number } = BuildCatalog.GridSnapPresets
local RAY_DISTANCE = 220

-- Theme Palette
local COLOR_BG_DARK = Color3.fromRGB(18, 22, 28)
local COLOR_BG_CARD = Color3.fromRGB(34, 41, 54)
local COLOR_STROKE = Color3.fromRGB(58, 68, 86)
local COLOR_TEXT_PRIMARY = Color3.fromRGB(238, 242, 248)
local COLOR_TEXT_MUTED = Color3.fromRGB(168, 180, 198)
local COLOR_ACCENT_ACTIVE = Color3.fromRGB(46, 134, 96)
local COLOR_ACCENT_STROKE = Color3.fromRGB(84, 212, 138)
local COLOR_DEMOLISH_ACTIVE = Color3.fromRGB(186, 54, 54)
local COLOR_DEMOLISH_STROKE = Color3.fromRGB(244, 96, 96)
local COLOR_GHOST_VALID = Color3.fromRGB(72, 224, 128)
local COLOR_GHOST_INVALID = Color3.fromRGB(232, 74, 74)
local COLOR_EXIT = Color3.fromRGB(92, 54, 58)
local COLOR_FEEDBACK_OK = Color3.fromRGB(42, 118, 76)
local COLOR_FEEDBACK_ERR = Color3.fromRGB(168, 48, 48)

-- Controller State
local isBuildMode = false
local isDemolishMode = false
local isActionInFlight = false
local selectedComponent: Types.ComponentId = COMPONENT_ORDER[1]
local selectedMaterial: Types.MaterialId = ComponentCatalog.Get(COMPONENT_ORDER[1]).DefaultMaterial
local currentYaw = 0
local gridPresetIndex = 1

local currentCandidatePos: Vector3? = nil
local currentCandidateInRange = false
local hoveredDemolishPartId: string? = nil
local feedbackGeneration = 0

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

-- === 3D Preview & Highlight Instances ===
local ghostPart = Instance.new("Part")
ghostPart.Name = "WarEverBuildGhost"
ghostPart.Anchored = true
ghostPart.CanCollide = false
ghostPart.CanQuery = false
ghostPart.CanTouch = false
ghostPart.CastShadow = false
ghostPart.Transparency = 0.5
ghostPart.TopSurface = Enum.SurfaceType.Smooth
ghostPart.BottomSurface = Enum.SurfaceType.Smooth
ghostPart.Parent = nil

local ghostSelectionBox = Instance.new("SelectionBox")
ghostSelectionBox.Name = "WarEverGhostBox"
ghostSelectionBox.LineThickness = 0.05
ghostSelectionBox.SurfaceTransparency = 0.85
ghostSelectionBox.Color3 = COLOR_GHOST_VALID
ghostSelectionBox.SurfaceColor3 = COLOR_GHOST_VALID
ghostSelectionBox.Adornee = ghostPart
ghostSelectionBox.Parent = ghostPart

local demolishSelectionBox = Instance.new("SelectionBox")
demolishSelectionBox.Name = "WarEverDemolishBox"
demolishSelectionBox.LineThickness = 0.07
demolishSelectionBox.SurfaceTransparency = 0.72
demolishSelectionBox.Color3 = COLOR_GHOST_INVALID
demolishSelectionBox.SurfaceColor3 = COLOR_GHOST_INVALID
demolishSelectionBox.Adornee = nil
demolishSelectionBox.Parent = playerGui

-- === Procedural UI (PlayerGui.WarEverBuildUI) ===
local existingGui: Instance? = playerGui:FindFirstChild("WarEverBuildUI")
if existingGui ~= nil then
	existingGui:Destroy()
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "WarEverBuildUI"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

-- Always-visible compact [B] Build toggle button at bottom-right.
local toggleBuildButton = Instance.new("TextButton")
toggleBuildButton.Name = "BuildToggleButton"
toggleBuildButton.AnchorPoint = Vector2.new(1, 1)
toggleBuildButton.Position = UDim2.new(1, -16, 1, -16)
toggleBuildButton.Size = UDim2.new(0, 122, 0, 42)
toggleBuildButton.BackgroundColor3 = COLOR_BG_DARK
toggleBuildButton.BackgroundTransparency = 0.08
toggleBuildButton.BorderSizePixel = 0
toggleBuildButton.Font = Enum.Font.GothamBold
toggleBuildButton.TextSize = 14
toggleBuildButton.TextColor3 = COLOR_TEXT_PRIMARY
toggleBuildButton.Text = "[B] Build"
toggleBuildButton.AutoButtonColor = true
toggleBuildButton.Parent = screenGui
addCorner(toggleBuildButton, 8)
local toggleBuildStroke = addStroke(toggleBuildButton, COLOR_STROKE, 1.5)

-- Crisp feedback banner directly above the Bottom-Center Build Dock.
local feedbackBanner = Instance.new("TextLabel")
feedbackBanner.Name = "BuildFeedbackBanner"
feedbackBanner.AnchorPoint = Vector2.new(0.5, 1)
feedbackBanner.Position = UDim2.new(0.5, 0, 1, -158)
feedbackBanner.Size = UDim2.new(0, 520, 0, 34)
feedbackBanner.BackgroundColor3 = COLOR_FEEDBACK_ERR
feedbackBanner.BackgroundTransparency = 0.08
feedbackBanner.BorderSizePixel = 0
feedbackBanner.Font = Enum.Font.GothamBold
feedbackBanner.TextSize = 13
feedbackBanner.TextColor3 = COLOR_TEXT_PRIMARY
feedbackBanner.Text = ""
feedbackBanner.Visible = false
feedbackBanner.Parent = screenGui
addCorner(feedbackBanner, 8)
addStroke(feedbackBanner, COLOR_STROKE, 1.25)

-- Bottom-Center Build Dock (visible only when Build Mode is ON).
local buildDock = Instance.new("Frame")
buildDock.Name = "BuildDock"
buildDock.AnchorPoint = Vector2.new(0.5, 1)
buildDock.Position = UDim2.new(0.5, 0, 1, -14)
buildDock.Size = UDim2.new(0, 680, 0, 134)
buildDock.BackgroundColor3 = COLOR_BG_DARK
buildDock.BackgroundTransparency = 0.06
buildDock.BorderSizePixel = 0
buildDock.Visible = false
buildDock.Parent = screenGui
addCorner(buildDock, 10)
addStroke(buildDock, COLOR_STROKE, 1.5)

local componentRow = Instance.new("Frame")
componentRow.Name = "ComponentRow"
componentRow.Position = UDim2.new(0, 10, 0, 10)
componentRow.Size = UDim2.new(1, -20, 0, 38)
componentRow.BackgroundTransparency = 1
componentRow.Parent = buildDock

local componentLayout = Instance.new("UIListLayout")
componentLayout.FillDirection = Enum.FillDirection.Horizontal
componentLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
componentLayout.VerticalAlignment = Enum.VerticalAlignment.Center
componentLayout.Padding = UDim.new(0, 6)
componentLayout.SortOrder = Enum.SortOrder.LayoutOrder
componentLayout.Parent = componentRow

local materialRow = Instance.new("Frame")
materialRow.Name = "MaterialRow"
materialRow.Position = UDim2.new(0, 10, 0, 56)
materialRow.Size = UDim2.new(1, -20, 0, 36)
materialRow.BackgroundTransparency = 1
materialRow.Parent = buildDock

local materialLayout = Instance.new("UIListLayout")
materialLayout.FillDirection = Enum.FillDirection.Horizontal
materialLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
materialLayout.VerticalAlignment = Enum.VerticalAlignment.Center
materialLayout.Padding = UDim.new(0, 6)
materialLayout.SortOrder = Enum.SortOrder.LayoutOrder
materialLayout.Parent = materialRow

local statusStrip = Instance.new("TextLabel")
statusStrip.Name = "StatusStrip"
statusStrip.Position = UDim2.new(0, 10, 0, 98)
statusStrip.Size = UDim2.new(1, -20, 0, 26)
statusStrip.BackgroundTransparency = 1
statusStrip.Font = Enum.Font.GothamMedium
statusStrip.TextSize = 12
statusStrip.TextColor3 = COLOR_TEXT_MUTED
statusStrip.Text = "[R] +15° | [Shift+R] +90° | Rot: 0° | [G] Grid: 2s | [V] Place"
statusStrip.Parent = buildDock

local componentButtons: { [Types.ComponentId]: { Button: TextButton, Stroke: UIStroke } } = {}
local demolishToggleButton: TextButton
local demolishToggleStroke: UIStroke

local function showFeedback(message: string, isSuccess: boolean): ()
	if message == "" then
		return
	end
	feedbackGeneration += 1
	local myGen = feedbackGeneration

	feedbackBanner.Text = message
	feedbackBanner.BackgroundColor3 = if isSuccess then COLOR_FEEDBACK_OK else COLOR_FEEDBACK_ERR
	feedbackBanner.Visible = true

	task.delay(2.8, function()
		if feedbackGeneration == myGen then
			feedbackBanner.Visible = false
		end
	end)
end

local function updateStatusStrip(): ()
	local gridVal = GRID_PRESETS[gridPresetIndex]
	local modeLabel = if isDemolishMode then "Demolish" else "Place"
	statusStrip.Text = `[R] +15° | [Shift+R] +90° | Rot: {currentYaw}° | [G] Grid: {gridVal}s | [V] {modeLabel}`
end

local function ensureValidSelectedMaterial(): ()
	if not BuildCatalog.IsMaterialAllowedForComponent(selectedComponent, selectedMaterial) then
		local compDef: Types.ComponentDef = ComponentCatalog.Get(selectedComponent)
		if BuildCatalog.IsMaterialAllowedForComponent(selectedComponent, compDef.DefaultMaterial) then
			selectedMaterial = compDef.DefaultMaterial
		else
			selectedMaterial = compDef.AllowedMaterials[1]
		end
	end
end

local function refreshGhostAppearance(): ()
	local compDef: Types.ComponentDef = ComponentCatalog.Get(selectedComponent)
	local matDef: Types.MaterialDef = MaterialCatalog.Get(selectedMaterial)
	ghostPart.Shape = compDef.Shape
	ghostPart.Size = compDef.Size
	ghostPart.Color = matDef.Color
	ghostPart.Material = matDef.RobloxMaterial
end

local function rebuildMaterialPills(): ()
	local children = materialRow:GetChildren()
	for i = 1, #children do
		local child = children[i]
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end

	ensureValidSelectedMaterial()
	local compDef: Types.ComponentDef = ComponentCatalog.Get(selectedComponent)
	local allowed: { Types.MaterialId } = compDef.AllowedMaterials

	for i = 1, #allowed do
		local matId: Types.MaterialId = allowed[i]
		local costMap = BuildCatalog.GetBuildCost(selectedComponent, matId)
		local costQty = if costMap ~= nil and costMap[matId] ~= nil then costMap[matId] else 0
		local isSelected = (matId == selectedMaterial)

		local pill = Instance.new("TextButton")
		pill.Name = `Mat_{matId}`
		pill.LayoutOrder = i
		pill.Size = UDim2.new(0, 108, 0, 32)
		pill.BackgroundColor3 = if isSelected then COLOR_ACCENT_ACTIVE else COLOR_BG_CARD
		pill.BorderSizePixel = 0
		pill.Font = Enum.Font.GothamMedium
		pill.TextSize = 11
		pill.TextColor3 = COLOR_TEXT_PRIMARY
		pill.Text = `{matId} ({costQty})`
		pill.AutoButtonColor = true
		pill.Parent = materialRow
		addCorner(pill, 6)
		addStroke(pill, if isSelected then COLOR_ACCENT_STROKE else COLOR_STROKE, if isSelected then 1.5 else 1)

		pill.MouseButton1Click:Connect(function()
			selectedMaterial = matId
			isDemolishMode = false
			rebuildMaterialPills()
			refreshGhostAppearance()
			updateStatusStrip()
		end)
	end
end

local function refreshDockVisuals(): ()
	for i = 1, #COMPONENT_ORDER do
		local compId: Types.ComponentId = COMPONENT_ORDER[i]
		local entry = componentButtons[compId]
		if entry ~= nil then
			local active = (not isDemolishMode) and (selectedComponent == compId)
			entry.Button.BackgroundColor3 = if active then COLOR_ACCENT_ACTIVE else COLOR_BG_CARD
			entry.Stroke.Color = if active then COLOR_ACCENT_STROKE else COLOR_STROKE
			entry.Stroke.Thickness = if active then 1.5 else 1
		end
	end

	demolishToggleButton.BackgroundColor3 = if isDemolishMode then COLOR_DEMOLISH_ACTIVE else COLOR_BG_CARD
	demolishToggleStroke.Color = if isDemolishMode then COLOR_DEMOLISH_STROKE else COLOR_STROKE
	demolishToggleStroke.Thickness = if isDemolishMode then 1.5 else 1

	toggleBuildButton.Text = if isBuildMode then "[B] Build: ON" else "[B] Build"
	toggleBuildButton.BackgroundColor3 = if isBuildMode then COLOR_ACCENT_ACTIVE else COLOR_BG_DARK
	toggleBuildStroke.Color = if isBuildMode then COLOR_ACCENT_STROKE else COLOR_STROKE

	buildDock.Visible = isBuildMode
	updateStatusStrip()
end

-- Build Component Row buttons.
for i = 1, #COMPONENT_ORDER do
	local compId: Types.ComponentId = COMPONENT_ORDER[i]
	local compDef: Types.ComponentDef = ComponentCatalog.Get(compId)

	local btn = Instance.new("TextButton")
	btn.Name = `Comp_{compId}`
	btn.LayoutOrder = i
	btn.Size = UDim2.new(0, 90, 0, 34)
	btn.BackgroundColor3 = COLOR_BG_CARD
	btn.BorderSizePixel = 0
	btn.Font = Enum.Font.GothamMedium
	btn.TextSize = 12
	btn.TextColor3 = COLOR_TEXT_PRIMARY
	btn.Text = compDef.DisplayName
	btn.AutoButtonColor = true
	btn.Parent = componentRow
	addCorner(btn, 6)
	local stroke = addStroke(btn, COLOR_STROKE, 1)

	componentButtons[compId] = {
		Button = btn,
		Stroke = stroke,
	}

	btn.MouseButton1Click:Connect(function()
		selectedComponent = compId
		isDemolishMode = false
		rebuildMaterialPills()
		refreshGhostAppearance()
		refreshDockVisuals()
	end)
end

-- [V] Demolish button in Component Row.
demolishToggleButton = Instance.new("TextButton")
demolishToggleButton.Name = "DemolishToggleButton"
demolishToggleButton.LayoutOrder = #COMPONENT_ORDER + 1
demolishToggleButton.Size = UDim2.new(0, 96, 0, 34)
demolishToggleButton.BackgroundColor3 = COLOR_BG_CARD
demolishToggleButton.BorderSizePixel = 0
demolishToggleButton.Font = Enum.Font.GothamBold
demolishToggleButton.TextSize = 12
demolishToggleButton.TextColor3 = COLOR_TEXT_PRIMARY
demolishToggleButton.Text = "[V] Demolish"
demolishToggleButton.AutoButtonColor = true
demolishToggleButton.Parent = componentRow
addCorner(demolishToggleButton, 6)
demolishToggleStroke = addStroke(demolishToggleButton, COLOR_STROKE, 1)

-- [B] Exit button in Component Row.
local exitBuildButton = Instance.new("TextButton")
exitBuildButton.Name = "ExitBuildButton"
exitBuildButton.LayoutOrder = #COMPONENT_ORDER + 2
exitBuildButton.Size = UDim2.new(0, 74, 0, 34)
exitBuildButton.BackgroundColor3 = COLOR_EXIT
exitBuildButton.BorderSizePixel = 0
exitBuildButton.Font = Enum.Font.GothamBold
exitBuildButton.TextSize = 12
exitBuildButton.TextColor3 = COLOR_TEXT_PRIMARY
exitBuildButton.Text = "[B] Exit"
exitBuildButton.AutoButtonColor = true
exitBuildButton.Parent = componentRow
addCorner(exitBuildButton, 6)
addStroke(exitBuildButton, COLOR_STROKE, 1)

local function setBuildMode(enabled: boolean): ()
	isBuildMode = enabled
	if not enabled then
		isDemolishMode = false
		currentCandidatePos = nil
		currentCandidateInRange = false
		hoveredDemolishPartId = nil
		ghostPart.Parent = nil
		demolishSelectionBox.Adornee = nil
	else
		rebuildMaterialPills()
		refreshGhostAppearance()
	end
	refreshDockVisuals()
end

local function toggleDemolishMode(): ()
	if not isBuildMode then
		return
	end
	isDemolishMode = not isDemolishMode
	if isDemolishMode then
		ghostPart.Parent = nil
		currentCandidatePos = nil
		currentCandidateInRange = false
	else
		demolishSelectionBox.Adornee = nil
		hoveredDemolishPartId = nil
		refreshGhostAppearance()
	end
	refreshDockVisuals()
end

toggleBuildButton.MouseButton1Click:Connect(function()
	setBuildMode(not isBuildMode)
end)

exitBuildButton.MouseButton1Click:Connect(function()
	setBuildMode(false)
end)

demolishToggleButton.MouseButton1Click:Connect(function()
	toggleDemolishMode()
end)

local function getLocalRootPosition(): Vector3?
	local character = localPlayer.Character
	if character == nil then
		return nil
	end
	local rootInst: Instance? = character:FindFirstChild("HumanoidRootPart")
	if rootInst == nil or not rootInst:IsA("BasePart") then
		return nil
	end
	return rootInst.Position
end

local function parseBuildResult(rawResult: unknown): (boolean, string)
	if typeof(rawResult) ~= "table" then
		return false, "Invalid server response"
	end
	local resultTable = rawResult :: { [unknown]: unknown }
	local rawSuccess: unknown = resultTable["Success"]
	local rawMessage: unknown = resultTable["Message"]
	local ok = (typeof(rawSuccess) == "boolean" and rawSuccess == true)
	local msg = if typeof(rawMessage) == "string" then rawMessage else "Action completed"
	return ok, msg
end

local function performPlaceAction(): ()
	if isActionInFlight or currentCandidatePos == nil then
		return
	end
	if not currentCandidateInRange then
		showFeedback("Too far away to build", false)
		return
	end

	local targetPos = currentCandidatePos
	local compId: Types.ComponentId = selectedComponent
	local matId: Types.MaterialId = selectedMaterial
	local yaw = currentYaw

	isActionInFlight = true
	local okCall, rawResult = pcall(function(): unknown
		return PlacePartRemote:InvokeServer({
			ComponentId = compId,
			MaterialId = matId,
			WorldPos = BuildCatalog.Vec3ToData(targetPos),
			RotY = yaw,
		})
	end)
	isActionInFlight = false

	if not okCall then
		showFeedback("Build request failed", false)
		return
	end

	local success, message = parseBuildResult(rawResult)
	if not success then
		showFeedback(message, false)
	end
end

local function performDemolishAction(): ()
	if isActionInFlight or hoveredDemolishPartId == nil then
		return
	end

	local partId = hoveredDemolishPartId
	isActionInFlight = true
	local okCall, rawResult = pcall(function(): unknown
		return DemolishPartRemote:InvokeServer(partId)
	end)
	isActionInFlight = false

	if not okCall then
		showFeedback("Demolish request failed", false)
		return
	end

	local success, message = parseBuildResult(rawResult)
	if not success then
		showFeedback(message, false)
	else
		showFeedback(message, true)
	end
end

-- === Input Handling ===
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	if input.UserInputType == Enum.UserInputType.Keyboard then
		if input.KeyCode == Enum.KeyCode.B then
			setBuildMode(not isBuildMode)
		elseif isBuildMode and input.KeyCode == Enum.KeyCode.R then
			local shiftHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
				or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
			local step = if shiftHeld then 90 else 15
			currentYaw = BuildCatalog.NormalizeYaw(currentYaw + step)
			updateStatusStrip()
		elseif isBuildMode and input.KeyCode == Enum.KeyCode.G then
			gridPresetIndex = (gridPresetIndex % #GRID_PRESETS) + 1
			updateStatusStrip()
		elseif isBuildMode and input.KeyCode == Enum.KeyCode.V then
			toggleDemolishMode()
		end
	elseif input.UserInputType == Enum.UserInputType.MouseButton1 then
		if not isBuildMode then
			return
		end
		if isDemolishMode then
			performDemolishAction()
		else
			performPlaceAction()
		end
	end
end)

-- === RenderStepped 3D Preview & Demolish Highlight ===
RunService.RenderStepped:Connect(function()
	if not isBuildMode then
		if ghostPart.Parent ~= nil then
			ghostPart.Parent = nil
		end
		if demolishSelectionBox.Adornee ~= nil then
			demolishSelectionBox.Adornee = nil
		end
		return
	end

	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end

	local mousePos = UserInputService:GetMouseLocation()
	local unitRay = camera:ViewportPointToRay(mousePos.X, mousePos.Y)
	local rayDir = unitRay.Direction * RAY_DISTANCE

	if isDemolishMode then
		if ghostPart.Parent ~= nil then
			ghostPart.Parent = nil
		end
		currentCandidatePos = nil
		currentCandidateInRange = false

		local demolishParams = RaycastParams.new()
		demolishParams.FilterType = Enum.RaycastFilterType.Include
		demolishParams.FilterDescendantsInstances = { assembliesFolder }

		local hit = Workspace:Raycast(unitRay.Origin, rayDir, demolishParams)
		if hit ~= nil and hit.Instance:IsA("BasePart") then
			local rawPartId: unknown = hit.Instance:GetAttribute("PartId")
			if typeof(rawPartId) == "string" then
				hoveredDemolishPartId = rawPartId
				demolishSelectionBox.Adornee = hit.Instance
				return
			end
		end

		hoveredDemolishPartId = nil
		demolishSelectionBox.Adornee = nil
		return
	end

	-- Place Mode: hide demolish highlight and update 15-degree surface-flush ghost preview.
	if demolishSelectionBox.Adornee ~= nil then
		demolishSelectionBox.Adornee = nil
	end
	hoveredDemolishPartId = nil

	local placeFilter: { Instance } = { kingdomWorldFolder, assembliesFolder, Workspace.Terrain }
	local baseplate: Instance? = Workspace:FindFirstChild("Baseplate")
	if baseplate ~= nil then
		table.insert(placeFilter, baseplate)
	end

	local placeParams = RaycastParams.new()
	placeParams.FilterType = Enum.RaycastFilterType.Include
	placeParams.FilterDescendantsInstances = placeFilter

	local hit = Workspace:Raycast(unitRay.Origin, rayDir, placeParams)
	if hit == nil then
		currentCandidatePos = nil
		currentCandidateInRange = false
		if ghostPart.Parent ~= nil then
			ghostPart.Parent = nil
		end
		return
	end

	local compDef: Types.ComponentDef = ComponentCatalog.Get(selectedComponent)
	local hitNormal = hit.Normal
	local normalOffset = BuildCatalog.GetNormalHalfExtent(compDef.Size, currentYaw, hitNormal)
	local rawPos = hit.Position + hitNormal * normalOffset
	local gridSize = GRID_PRESETS[gridPresetIndex]

	local candidatePos: Vector3
	if math.abs(hitNormal.Y) >= 0.75 then
		local snapped = BuildCatalog.SnapPosition(rawPos, gridSize)
		candidatePos = Vector3.new(snapped.X, rawPos.Y, snapped.Z)
	else
		local snappedY = math.floor(rawPos.Y / gridSize + 0.5) * gridSize
		local horizNormal = Vector3.new(hitNormal.X, 0, hitNormal.Z)
		if horizNormal.Magnitude > 1e-4 then
			local nUnit = horizNormal.Unit
			local tangent = Vector3.new(-nUnit.Z, 0, nUnit.X)
			local nCoord = rawPos:Dot(nUnit)
			local tCoord = rawPos:Dot(tangent)
			local snappedT = math.floor(tCoord / gridSize + 0.5) * gridSize
			local flushXZ = nUnit * nCoord + tangent * snappedT
			candidatePos = Vector3.new(flushXZ.X, snappedY, flushXZ.Z)
		else
			local snapped = BuildCatalog.SnapPosition(rawPos, gridSize)
			candidatePos = Vector3.new(snapped.X, snappedY, snapped.Z)
		end
	end

	currentCandidatePos = candidatePos

	local rootPos = getLocalRootPosition()
	local inRange = (rootPos ~= nil) and ((rootPos - candidatePos).Magnitude <= BuildCatalog.MaxPlaceDistance)
	currentCandidateInRange = inRange

	ghostPart.CFrame = CFrame.new(candidatePos) * CFrame.Angles(0, math.rad(currentYaw), 0)
	local indicatorColor = if inRange then COLOR_GHOST_VALID else COLOR_GHOST_INVALID
	ghostSelectionBox.Color3 = indicatorColor
	ghostSelectionBox.SurfaceColor3 = indicatorColor

	if ghostPart.Parent == nil then
		ghostPart.Parent = Workspace
	end
end)

-- Initial setup.
rebuildMaterialPills()
refreshGhostAppearance()
refreshDockVisuals()