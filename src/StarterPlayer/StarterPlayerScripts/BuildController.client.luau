--!strict
-- src/StarterPlayer/StarterPlayerScripts/BuildController.client.luau
-- Milestone 0.5.5: Pure 3D Building & Blueprint World Controller (Center-Align Snap, 15/90 deg, SaveBP Popup, Multi-Part StampBP Ghost).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)
local ClientState = require(StarterPlayer.StarterPlayerScripts.Client.ClientState)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local PlacePartRF = Remotes:WaitForChild("PlacePart") :: RemoteFunction
local DemolishPartRF = Remotes:WaitForChild("DemolishPart") :: RemoteFunction
local SaveBlueprintRF = Remotes:WaitForChild("SaveBlueprint") :: RemoteFunction
local ListBlueprintsRF = Remotes:WaitForChild("ListBlueprints") :: RemoteFunction
local StampBlueprintRF = Remotes:WaitForChild("StampBlueprint") :: RemoteFunction
local BlueprintsUpdatedRE = Remotes:WaitForChild("BlueprintsUpdated") :: RemoteEvent

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

-- Colors
local COLOR_VALID = Color3.fromRGB(64, 214, 124)
local COLOR_INVALID = Color3.fromRGB(224, 72, 72)
local COLOR_CYAN = Color3.fromRGB(56, 208, 224)
local COLOR_BG = Color3.fromRGB(20, 24, 32)
local COLOR_SURFACE = Color3.fromRGB(32, 38, 50)
local COLOR_TEXT = Color3.fromRGB(238, 242, 248)
local COLOR_BORDER = Color3.fromRGB(68, 78, 98)

-- World containers
local assembliesFolder = Workspace:WaitForChild("Assemblies")
local kingdomWorldFolder = Workspace:WaitForChild("KingdomWorld")

-- Ghost & Highlight containers
local ghostFolder = Instance.new("Folder")
ghostFolder.Name = "WarEverBuildGhost"
ghostFolder.Parent = Workspace

local highlightGui = Instance.new("ScreenGui")
highlightGui.Name = "WarEverBuildOverlays"
highlightGui.ResetOnSpawn = false
highlightGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
highlightGui.Parent = playerGui

local selectionFolder = Instance.new("Folder")
selectionFolder.Name = "BuildSelectionBoxes"
selectionFolder.Parent = highlightGui

-- State
local placeGhostPart: Part? = nil
local placeGhostBox: SelectionBox? = nil
local stampGhostParts: { { Part: Part, Spec: Types.BlueprintPartSpec } } = {}
local stampGhostBpId: string? = nil

local currentPlacePos: Vector3? = nil
local currentPlaceValid = false
local hoveredDemolishPartId: string? = nil
local hoveredSaveAssemblyId: string? = nil
local pendingSaveAssemblyId: string? = nil
local isActionBusy = false

--------------------------------------------------------------------------------
-- COMPACT SAVE BLUEPRINT NAME POPUP (Only UI owned by BuildController)
--------------------------------------------------------------------------------
local savePopup = Instance.new("Frame")
savePopup.Name = "SaveBlueprintPopup"
savePopup.AnchorPoint = Vector2.new(0.5, 0.5)
savePopup.Size = UDim2.new(0, 300, 0, 126)
savePopup.Position = UDim2.new(0.5, 0, 0.5, 0)
savePopup.BackgroundColor3 = COLOR_BG
savePopup.Visible = false
savePopup.ClipsDescendants = true
savePopup.Parent = highlightGui

local popCorner = Instance.new("UICorner")
popCorner.CornerRadius = UDim.new(0, 9)
popCorner.Parent = savePopup

local popStroke = Instance.new("UIStroke")
popStroke.Color = COLOR_CYAN
popStroke.Thickness = 1.5
popStroke.Parent = savePopup

local popTitle = Instance.new("TextLabel")
popTitle.Size = UDim2.new(1, -20, 0, 24)
popTitle.Position = UDim2.new(0, 10, 0, 8)
popTitle.BackgroundTransparency = 1
popTitle.Font = Enum.Font.GothamBold
popTitle.TextSize = 14
popTitle.TextColor3 = COLOR_CYAN
popTitle.TextXAlignment = Enum.TextXAlignment.Left
popTitle.Text = "Save Blueprint"
popTitle.Parent = savePopup

local nameInput = Instance.new("TextBox")
nameInput.Size = UDim2.new(1, -20, 0, 34)
nameInput.Position = UDim2.new(0, 10, 0, 38)
nameInput.BackgroundColor3 = COLOR_SURFACE
nameInput.TextColor3 = COLOR_TEXT
nameInput.PlaceholderColor3 = Color3.fromRGB(140, 150, 168)
nameInput.PlaceholderText = "Enter blueprint name..."
nameInput.Font = Enum.Font.GothamMedium
nameInput.TextSize = 13
nameInput.ClearTextOnFocus = false
nameInput.Text = ""
nameInput.Parent = savePopup

local inCorner = Instance.new("UICorner")
inCorner.CornerRadius = UDim.new(0, 6)
inCorner.Parent = nameInput

local inStroke = Instance.new("UIStroke")
inStroke.Color = COLOR_BORDER
inStroke.Thickness = 1
inStroke.Parent = nameInput

local confirmSaveBtn = Instance.new("TextButton")
confirmSaveBtn.Size = UDim2.new(0, 132, 0, 30)
confirmSaveBtn.Position = UDim2.new(0, 10, 1, -38)
confirmSaveBtn.BackgroundColor3 = COLOR_VALID
confirmSaveBtn.TextColor3 = COLOR_BG
confirmSaveBtn.Font = Enum.Font.GothamBold
confirmSaveBtn.TextSize = 12
confirmSaveBtn.Text = "Save"
confirmSaveBtn.Parent = savePopup

local saveBtnCorner = Instance.new("UICorner")
saveBtnCorner.CornerRadius = UDim.new(0, 6)
saveBtnCorner.Parent = confirmSaveBtn

local cancelSaveBtn = Instance.new("TextButton")
cancelSaveBtn.Size = UDim2.new(0, 132, 0, 30)
cancelSaveBtn.Position = UDim2.new(1, -142, 1, -38)
cancelSaveBtn.BackgroundColor3 = COLOR_INVALID
cancelSaveBtn.TextColor3 = COLOR_TEXT
cancelSaveBtn.Font = Enum.Font.GothamBold
cancelSaveBtn.TextSize = 12
cancelSaveBtn.Text = "Cancel"
cancelSaveBtn.Parent = savePopup

local cancelBtnCorner = Instance.new("UICorner")
cancelBtnCorner.CornerRadius = UDim.new(0, 6)
cancelBtnCorner.Parent = cancelSaveBtn

local function closeSavePopup()
	pendingSaveAssemblyId = nil
	savePopup.Visible = false
	nameInput.Text = ""
end

local function submitSaveBlueprint()
	local targetAssemblyId = pendingSaveAssemblyId
	if targetAssemblyId == nil or isActionBusy then
		return
	end
	local bpName = string.gsub(nameInput.Text, "^%s*(.-)%s*$", "%1")
	if bpName == "" then
		bpName = "Blueprint"
	end

	isActionBusy = true
	closeSavePopup()

	task.spawn(function()
		local ok, res = pcall(function()
			return SaveBlueprintRF:InvokeServer(targetAssemblyId, bpName)
		end)
		isActionBusy = false
		if not ok then
			ClientState.ShowToast("Save blueprint failed.", true)
		elseif typeof(res) == "table" then
			local actionRes = res :: Types.BlueprintActionResult
			ClientState.ShowToast(actionRes.Message, not actionRes.Success)
			if actionRes.Success then
				ClientState.SetMode("None")
			end
		end
	end)
end

-- Use MouseButton1Down so clicking while TextBox is focused never eats the click
confirmSaveBtn.MouseButton1Down:Connect(function()
	submitSaveBlueprint()
end)

cancelSaveBtn.MouseButton1Down:Connect(function()
	closeSavePopup()
end)

nameInput.FocusLost:Connect(function(enterPressed: boolean)
	if enterPressed then
		submitSaveBlueprint()
	end
end)

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------
local function isBuildMode(mode: string): boolean
	return mode == "Place" or mode == "Demolish" or mode == "SaveBP" or mode == "StampBP"
end

local function clearSelectionBoxes()
	local children = selectionFolder:GetChildren()
	for i = 1, #children do
		children[i]:Destroy()
	end
end

local function addSelectionBox(adornee: Instance, color: Color3, surfaceAlpha: number)
	local box = Instance.new("SelectionBox")
	box.Color3 = color
	box.SurfaceColor3 = color
	box.SurfaceTransparency = surfaceAlpha
	box.LineThickness = 0.045
	box.Adornee = adornee
	box.Parent = selectionFolder
end

local function destroyPlaceGhost()
	if placeGhostPart ~= nil then
		placeGhostPart:Destroy()
		placeGhostPart = nil
	end
	if placeGhostBox ~= nil then
		placeGhostBox:Destroy()
		placeGhostBox = nil
	end
end

local function destroyStampGhost()
	for i = 1, #stampGhostParts do
		stampGhostParts[i].Part:Destroy()
	end
	table.clear(stampGhostParts)
	stampGhostBpId = nil
end

local function clearAllVisuals()
	destroyPlaceGhost()
	destroyStampGhost()
	clearSelectionBoxes()
	currentPlacePos = nil
	currentPlaceValid = false
	hoveredDemolishPartId = nil
	hoveredSaveAssemblyId = nil
end

local function getCharacterRootPos(): Vector3?
	local char = localPlayer.Character
	if char == nil then
		return nil
	end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp ~= nil and hrp:IsA("BasePart") then
		return hrp.Position
	end
	return nil
end

local function getSelectedBlueprint(): Types.BlueprintData?
	local targetId = ClientState.SelectedBlueprintId
	if targetId == nil then
		return nil
	end
	for i = 1, #ClientState.Blueprints do
		if ClientState.Blueprints[i].BlueprintId == targetId then
			return ClientState.Blueprints[i]
		end
	end
	return nil
end

local function ensurePlaceGhost()
	local compDef = ComponentCatalog.Get(ClientState.SelectedComponentId)
	local matDef = MaterialCatalog.Get(ClientState.SelectedMaterialId)

	if placeGhostPart == nil then
		local p = Instance.new("Part")
		p.Name = "PlaceGhost"
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = false
		p.Transparency = 0.45
		p.Parent = ghostFolder
		placeGhostPart = p

		local box = Instance.new("SelectionBox")
		box.LineThickness = 0.04
		box.SurfaceTransparency = 0.85
		box.Adornee = p
		box.Parent = highlightGui
		placeGhostBox = box
	end

	local ghost = placeGhostPart
	if ghost ~= nil then
		ghost.Shape = compDef.Shape
		ghost.Size = compDef.Size
		ghost.Color = matDef.Color
		ghost.Material = matDef.RobloxMaterial
	end
end

local function ensureStampGhost(bp: Types.BlueprintData)
	if stampGhostBpId == bp.BlueprintId and #stampGhostParts == #bp.Parts then
		return
	end
	destroyStampGhost()
	stampGhostBpId = bp.BlueprintId

	for i = 1, #bp.Parts do
		local spec = bp.Parts[i]
		local compDef = ComponentCatalog.Get(spec.ComponentId)
		local matDef = MaterialCatalog.Get(spec.MaterialId)

		local p = Instance.new("Part")
		p.Name = "StampGhost_" .. tostring(i)
		p.Shape = compDef.Shape
		p.Size = BuildCatalog.DataToVec3(spec.Size)
		p.Color = matDef.Color
		p.Material = matDef.RobloxMaterial
		p.Transparency = 0.5
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = false
		p.CastShadow = false
		p.Parent = ghostFolder

		table.insert(stampGhostParts, { Part = p, Spec = spec })
	end
end

local function raycastFromCursor(maxDist: number): RaycastResult?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local mousePos = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mousePos.X, mousePos.Y)

	local excludeList: { Instance } = { ghostFolder }
	if localPlayer.Character ~= nil then
		table.insert(excludeList, localPlayer.Character)
	end
	local activeUnits = Workspace:FindFirstChild("ActiveUnits")
	if activeUnits ~= nil then
		table.insert(excludeList, activeUnits)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excludeList

	return Workspace:Raycast(ray.Origin, ray.Direction * maxDist, params)
end

local function snapScalar(v: number, step: number): number
	if step <= 0 then
		return v
	end
	return math.floor(v / step + 0.5) * step
end

local function computeSnappedPlacePos(hit: RaycastResult, compSize: Vector3, yawDeg: number): Vector3
	local hitPos = hit.Position
	local hitNormal = hit.Normal
	local halfExtent = BuildCatalog.GetNormalHalfExtent(compSize, yawDeg, hitNormal)
	local basePos = hitPos + hitNormal * halfExtent
	local gridSize = ClientState.GetGridSnapSize()

	local hitInst = hit.Instance
	if ClientState.CenterSnap and hitInst:IsA("BasePart") and hitInst:IsDescendantOf(assembliesFolder) then
		local partPos = hitInst.Position
		if math.abs(hitNormal.Y) > 0.7 then
			-- Top or bottom face: align X and Z dead-center on hit part, keep flush Y
			return Vector3.new(partPos.X, basePos.Y, partPos.Z)
		else
			-- Side face: align Y and face-tangent horizontal axis to hit part center
			local horizNormal = Vector3.new(hitNormal.X, 0, hitNormal.Z)
			if horizNormal.Magnitude > 1e-4 then
				horizNormal = horizNormal.Unit
				local offsetAlongNormal = (basePos - partPos):Dot(horizNormal)
				return Vector3.new(
					partPos.X + horizNormal.X * offsetAlongNormal,
					partPos.Y,
					partPos.Z + horizNormal.Z * offsetAlongNormal
				)
			end
			return Vector3.new(basePos.X, partPos.Y, basePos.Z)
		end
	end

	-- Standard grid-snapped X/Z with flush Y on ground/terrain/Baseplate/KingdomWorld
	local snappedX = snapScalar(basePos.X, gridSize)
	local snappedZ = snapScalar(basePos.Z, gridSize)
	local finalY = if math.abs(hitNormal.Y) > 0.7 then basePos.Y else snapScalar(basePos.Y, gridSize)
	return Vector3.new(snappedX, finalY, snappedZ)
end

--------------------------------------------------------------------------------
-- RENDERSTEPPED GHOST & HIGHLIGHT LOOP
--------------------------------------------------------------------------------
RunService.RenderStepped:Connect(function()
	local mode = ClientState.Mode
	if not isBuildMode(mode) or ClientState.BagOpen or pendingSaveAssemblyId ~= nil then
		if placeGhostPart ~= nil or #stampGhostParts > 0 then
			destroyPlaceGhost()
			destroyStampGhost()
		end
		if mode ~= "SaveBP" then
			clearSelectionBoxes()
		end
		return
	end

	local rootPos = getCharacterRootPos()

	if mode == "Place" then
		destroyStampGhost()
		clearSelectionBoxes()
		ensurePlaceGhost()

		local hit = raycastFromCursor(160)
		local ghost = placeGhostPart
		local box = placeGhostBox
		if hit == nil or ghost == nil then
			currentPlacePos = nil
			currentPlaceValid = false
			if ghost ~= nil then
				ghost.Transparency = 1
			end
			if box ~= nil then
				box.Visible = false
			end
			return
		end

		local yaw = BuildCatalog.NormalizeYaw(ClientState.RotY)
		local compDef = ComponentCatalog.Get(ClientState.SelectedComponentId)
		local snappedPos = computeSnappedPlacePos(hit, compDef.Size, yaw)

		currentPlacePos = snappedPos
		local withinRange = rootPos == nil or (snappedPos - rootPos).Magnitude <= BuildCatalog.MaxPlaceDistance
		currentPlaceValid = withinRange

		ghost.Transparency = 0.45
		ghost.CFrame = CFrame.new(snappedPos) * CFrame.Angles(0, math.rad(yaw), 0)
		if box ~= nil then
			box.Visible = true
			local tint = if withinRange then COLOR_VALID else COLOR_INVALID
			box.Color3 = tint
			box.SurfaceColor3 = tint
		end
		return
	end

	if mode == "StampBP" then
		destroyPlaceGhost()
		clearSelectionBoxes()

		local bp = getSelectedBlueprint()
		if bp == nil then
			destroyStampGhost()
			currentPlacePos = nil
			currentPlaceValid = false
			return
		end

		ensureStampGhost(bp)
		local hit = raycastFromCursor(160)
		if hit == nil then
			currentPlacePos = nil
			currentPlaceValid = false
			for i = 1, #stampGhostParts do
				stampGhostParts[i].Part.Transparency = 1
			end
			return
		end

		local gridSize = ClientState.GetGridSnapSize()
		local anchorPos = Vector3.new(
			snapScalar(hit.Position.X, gridSize),
			hit.Position.Y,
			snapScalar(hit.Position.Z, gridSize)
		)
		local yaw = BuildCatalog.NormalizeYaw(ClientState.RotY)
		local anchorCF = CFrame.new(anchorPos) * CFrame.Angles(0, math.rad(yaw), 0)

		currentPlacePos = anchorPos
		local withinRange = rootPos == nil or (anchorPos - rootPos).Magnitude <= BuildCatalog.MaxPlaceDistance
		currentPlaceValid = withinRange

		for i = 1, #stampGhostParts do
			local entry = stampGhostParts[i]
			local spec = entry.Spec
			local relCF = CFrame.new(spec.RelPos.X, spec.RelPos.Y, spec.RelPos.Z)
				* CFrame.Angles(math.rad(spec.RelRot.X), math.rad(spec.RelRot.Y), math.rad(spec.RelRot.Z))
			entry.Part.CFrame = anchorCF * relCF
			entry.Part.Transparency = if withinRange then 0.48 else 0.72
		end
		return
	end

	if mode == "Demolish" then
		destroyPlaceGhost()
		destroyStampGhost()
		clearSelectionBoxes()
		hoveredDemolishPartId = nil

		local hit = raycastFromCursor(140)
		if hit == nil or not hit.Instance:IsA("BasePart") or not hit.Instance:IsDescendantOf(assembliesFolder) then
			return
		end
		local part = hit.Instance
		local partIdAttr = part:GetAttribute("PartId")
		local ownerAttr = part:GetAttribute("OwnerUserId")
		local isDeployedAttr = part:GetAttribute("IsDeployedUnit")

		if
			typeof(partIdAttr) == "string"
			and partIdAttr ~= ""
			and ownerAttr == localPlayer.UserId
			and isDeployedAttr ~= true
		then
			local withinRange = rootPos == nil or (part.Position - rootPos).Magnitude <= BuildCatalog.MaxDemolishDistance
			if withinRange then
				hoveredDemolishPartId = partIdAttr
				addSelectionBox(part, COLOR_INVALID, 0.72)
			end
		end
		return
	end

	if mode == "SaveBP" then
		destroyPlaceGhost()
		destroyStampGhost()
		clearSelectionBoxes()
		hoveredSaveAssemblyId = nil

		local hit = raycastFromCursor(160)
		if hit == nil or not hit.Instance:IsA("BasePart") or not hit.Instance:IsDescendantOf(assembliesFolder) then
			return
		end

		local hitPart = hit.Instance
		local assemblyAttr = hitPart:GetAttribute("AssemblyId")
		local ownerAttr = hitPart:GetAttribute("OwnerUserId")
		local isDeployedAttr = hitPart:GetAttribute("IsDeployedUnit")

		if
			typeof(assemblyAttr) == "string"
			and assemblyAttr ~= ""
			and ownerAttr == localPlayer.UserId
			and isDeployedAttr ~= true
		then
			hoveredSaveAssemblyId = assemblyAttr
			local descendants = assembliesFolder:GetDescendants()
			for i = 1, #descendants do
				local inst = descendants[i]
				if inst:IsA("BasePart") and inst:GetAttribute("AssemblyId") == assemblyAttr then
					addSelectionBox(inst, COLOR_CYAN, 0.78)
				end
			end
		end
	end
end)

--------------------------------------------------------------------------------
-- INPUT HANDLING (R, Shift+R, G, F, V, C, X, Left-Click)
--------------------------------------------------------------------------------
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end

	local mode = ClientState.Mode

	if input.KeyCode == Enum.KeyCode.V then
		ClientState.SetMode(if mode == "Demolish" then "Place" else "Demolish")
		return
	elseif input.KeyCode == Enum.KeyCode.C then
		ClientState.SetMode(if mode == "SaveBP" then "Place" else "SaveBP")
		return
	elseif input.KeyCode == Enum.KeyCode.X then
		if pendingSaveAssemblyId ~= nil then
			closeSavePopup()
		end
		return
	end

	if not isBuildMode(mode) or ClientState.BagOpen or pendingSaveAssemblyId ~= nil then
		return
	end

	if input.KeyCode == Enum.KeyCode.R then
		local isShift = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
		ClientState.StepRotY(if isShift then 90 else 15)
		return
	elseif input.KeyCode == Enum.KeyCode.G then
		ClientState.CycleGridSnap()
		return
	elseif input.KeyCode == Enum.KeyCode.F then
		ClientState.ToggleCenterSnap()
		return
	end

	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if isActionBusy then
			return
		end

		if mode == "Place" then
			local pos = currentPlacePos
			if pos == nil or not currentPlaceValid then
				ClientState.ShowToast("Move closer or aim at a valid surface.", true)
				return
			end
			isActionBusy = true
			local compId = ClientState.SelectedComponentId
			local matId = ClientState.SelectedMaterialId
			local yaw = BuildCatalog.NormalizeYaw(ClientState.RotY)

			task.spawn(function()
				local ok, res = pcall(function()
					return PlacePartRF:InvokeServer({
						ComponentId = compId,
						MaterialId = matId,
						WorldPos = BuildCatalog.Vec3ToData(pos),
						RotY = yaw,
					})
				end)
				isActionBusy = false
				if not ok then
					ClientState.ShowToast("Placement request failed.", true)
				elseif typeof(res) == "table" then
					local r = res :: Types.BuildActionResult
					if not r.Success then
						ClientState.ShowToast(r.Message, true)
					end
				end
			end)
			return
		end

		if mode == "StampBP" then
			local bp = getSelectedBlueprint()
			local pos = currentPlacePos
			if bp == nil or pos == nil or not currentPlaceValid then
				ClientState.ShowToast("Aim within range to stamp blueprint.", true)
				return
			end
			isActionBusy = true
			local yaw = BuildCatalog.NormalizeYaw(ClientState.RotY)
			local bpId = bp.BlueprintId

			task.spawn(function()
				local ok, res = pcall(function()
					return StampBlueprintRF:InvokeServer({
						BlueprintId = bpId,
						WorldPos = BuildCatalog.Vec3ToData(pos),
						RotY = yaw,
					})
				end)
				isActionBusy = false
				if not ok then
					ClientState.ShowToast("Stamp blueprint failed.", true)
				elseif typeof(res) == "table" then
					local r = res :: Types.BlueprintActionResult
					ClientState.ShowToast(r.Message, not r.Success)
				end
			end)
			return
		end

		if mode == "Demolish" then
			local partId = hoveredDemolishPartId
			if partId == nil then
				return
			end
			isActionBusy = true
			task.spawn(function()
				local ok, res = pcall(function()
					return DemolishPartRF:InvokeServer(partId)
				end)
				isActionBusy = false
				if not ok then
					ClientState.ShowToast("Demolish failed.", true)
				elseif typeof(res) == "table" then
					local r = res :: Types.BuildActionResult
					ClientState.ShowToast(r.Message, not r.Success)
				end
			end)
			return
		end

		if mode == "SaveBP" then
			local assemblyId = hoveredSaveAssemblyId
			if assemblyId == nil then
				ClientState.ShowToast("Click one of your structures to save as a blueprint.", true)
				return
			end
			pendingSaveAssemblyId = assemblyId
			nameInput.Text = ""
			savePopup.Visible = true
			nameInput:CaptureFocus()
		end
	end
end)

--------------------------------------------------------------------------------
-- CLIENT STATE & BLUEPRINT SYNC
--------------------------------------------------------------------------------
ClientState.OnChanged(function(eventName: string)
	if eventName == "Mode" or eventName == "Bag" then
		if not isBuildMode(ClientState.Mode) or ClientState.BagOpen then
			clearAllVisuals()
			if ClientState.Mode ~= "SaveBP" then
				closeSavePopup()
			end
		end
	elseif eventName == "Selection" then
		if ClientState.Mode == "Place" then
			ensurePlaceGhost()
		elseif ClientState.Mode == "StampBP" then
			destroyStampGhost()
		end
	end
end)

BlueprintsUpdatedRE.OnClientEvent:Connect(function(rawList: unknown)
	if typeof(rawList) == "table" then
		ClientState.SetBlueprints(rawList :: { Types.BlueprintData })
	end
end)

task.spawn(function()
	local ok, res = pcall(function()
		return ListBlueprintsRF:InvokeServer()
	end)
	if ok and typeof(res) == "table" then
		ClientState.SetBlueprints(res :: { Types.BlueprintData })
	end
end)

-- Reference kingdomWorldFolder so Luau lint recognizes workspace dependency
local _ = kingdomWorldFolder

print("[War-Ever] BuildController 0.5.5 active")
