--!strict
-- src/StarterPlayer/StarterPlayerScripts/UnitController.client.luau
-- Milestone 0.5.5: Pure 3D Unit World Controller (Deploy Hover Gold Highlight, Move Mode Green Highlight, 1.2s Waypoint Ring, Live Unit Sync).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterPlayer = game:GetService("StarterPlayer")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Types = require(ReplicatedStorage.Shared.Types)
local ClientState = require(StarterPlayer.StarterPlayerScripts.Client.ClientState)

local Remotes = ReplicatedStorage:WaitForChild("Remotes")
local DeployUnitRF = Remotes:WaitForChild("DeployUnit") :: RemoteFunction
local CommandUnitMoveRF = Remotes:WaitForChild("CommandUnitMove") :: RemoteFunction
local ListUnitsRF = Remotes:WaitForChild("ListUnits") :: RemoteFunction
local UnitsUpdatedRE = Remotes:WaitForChild("UnitsUpdated") :: RemoteEvent

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

local assembliesFolder = Workspace:WaitForChild("Assemblies")
local kingdomWorldFolder = Workspace:WaitForChild("KingdomWorld")

-- Colors
local COLOR_GOLD = Color3.fromRGB(235, 185, 52)
local COLOR_GREEN = Color3.fromRGB(64, 214, 124)

-- Overlay Container (inside PlayerGui so raycasts ignore SelectionBoxes)
local oldOverlay = playerGui:FindFirstChild("WarEverUnitOverlays")
if oldOverlay ~= nil then
	oldOverlay:Destroy()
end

local overlayGui = Instance.new("ScreenGui")
overlayGui.Name = "WarEverUnitOverlays"
overlayGui.ResetOnSpawn = false
overlayGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
overlayGui.Parent = playerGui

local deployBoxFolder = Instance.new("Folder")
deployBoxFolder.Name = "DeploySelectionBoxes"
deployBoxFolder.Parent = overlayGui

local moveBoxFolder = Instance.new("Folder")
moveBoxFolder.Name = "MoveSelectionBoxes"
moveBoxFolder.Parent = overlayGui

-- State
local hoveredDeployAssemblyId: string? = nil
local highlightedDeployAssemblyId: string? = nil
local highlightedMoveUnitId: string? = nil
local isActionBusy = false

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------
local function clearFolder(folder: Folder)
	local children = folder:GetChildren()
	for i = 1, #children do
		children[i]:Destroy()
	end
end

local function addSelectionBox(parent: Folder, adornee: BasePart, color: Color3, surfaceAlpha: number)
	local box = Instance.new("SelectionBox")
	box.Color3 = color
	box.SurfaceColor3 = color
	box.SurfaceTransparency = surfaceAlpha
	box.LineThickness = 0.045
	box.Adornee = adornee
	box.Parent = parent
end

local function clearDeployBoxes()
	if highlightedDeployAssemblyId ~= nil then
		clearFolder(deployBoxFolder)
		highlightedDeployAssemblyId = nil
	end
end

local function clearMoveBoxes()
	if highlightedMoveUnitId ~= nil then
		clearFolder(moveBoxFolder)
		highlightedMoveUnitId = nil
	end
end

local function highlightDeployAssembly(assemblyId: string?)
	if highlightedDeployAssemblyId == assemblyId then
		return
	end
	clearFolder(deployBoxFolder)
	highlightedDeployAssemblyId = assemblyId
	if assemblyId == nil then
		return
	end

	local descendants = assembliesFolder:GetDescendants()
	for i = 1, #descendants do
		local inst = descendants[i]
		if inst:IsA("BasePart") and inst:GetAttribute("AssemblyId") == assemblyId then
			addSelectionBox(deployBoxFolder, inst, COLOR_GOLD, 0.78)
		end
	end
end

local function highlightSelectedUnit(unitId: string?)
	if highlightedMoveUnitId == unitId then
		return
	end
	clearFolder(moveBoxFolder)
	highlightedMoveUnitId = unitId
	if unitId == nil then
		return
	end

	local foundAny = false
	local activeUnits = Workspace:FindFirstChild("ActiveUnits")
	if activeUnits ~= nil then
		local direct = activeUnits:FindFirstChild(unitId)
		if direct ~= nil then
			local parts = direct:GetDescendants()
			for i = 1, #parts do
				local inst = parts[i]
				if inst:IsA("BasePart") then
					addSelectionBox(moveBoxFolder, inst, COLOR_GREEN, 0.76)
					foundAny = true
				end
			end
			if direct:IsA("BasePart") then
				addSelectionBox(moveBoxFolder, direct, COLOR_GREEN, 0.76)
				foundAny = true
			end
		else
			local allActive = activeUnits:GetDescendants()
			for i = 1, #allActive do
				local inst = allActive[i]
				if
					inst:IsA("BasePart")
					and (inst:GetAttribute("UnitId") == unitId or inst:GetAttribute("AssemblyId") == unitId)
				then
					addSelectionBox(moveBoxFolder, inst, COLOR_GREEN, 0.76)
					foundAny = true
				end
			end
		end
	end

	if not foundAny then
		local descendants = assembliesFolder:GetDescendants()
		for i = 1, #descendants do
			local inst = descendants[i]
			if
				inst:IsA("BasePart")
				and (inst:GetAttribute("AssemblyId") == unitId or inst:GetAttribute("UnitId") == unitId)
			then
				addSelectionBox(moveBoxFolder, inst, COLOR_GREEN, 0.76)
			end
		end
	end
end

local function spawnWaypointRing(worldPos: Vector3)
	local ring = Instance.new("Part")
	ring.Name = "UnitWaypointRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanTouch = false
	ring.CanQuery = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = COLOR_GREEN
	ring.Transparency = 0.25
	ring.Size = Vector3.new(0.22, 2.8, 2.8)
	ring.CFrame = CFrame.new(worldPos + Vector3.new(0, 0.14, 0)) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = Workspace

	local tween = TweenService:Create(
		ring,
		TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{
			Size = Vector3.new(0.12, 5.8, 5.8),
			Transparency = 1,
		}
	)
	tween:Play()
	Debris:AddItem(ring, 1.25)
end

local function raycastFromCursor(maxDist: number, excludeActiveUnits: boolean): RaycastResult?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end
	local mousePos = UserInputService:GetMouseLocation()
	local ray = camera:ViewportPointToRay(mousePos.X, mousePos.Y)

	local excludeList: { Instance } = {}
	if localPlayer.Character ~= nil then
		table.insert(excludeList, localPlayer.Character)
	end
	if excludeActiveUnits then
		local activeUnits = Workspace:FindFirstChild("ActiveUnits")
		if activeUnits ~= nil then
			table.insert(excludeList, activeUnits)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excludeList

	return Workspace:Raycast(ray.Origin, ray.Direction * maxDist, params)
end

local function applyUnitsList(rawList: unknown)
	if typeof(rawList) ~= "table" then
		return
	end
	local incoming = rawList :: { Types.UnitSnapshot }
	local ownedUnits: { Types.UnitSnapshot } = {}
	for i = 1, #incoming do
		local snap = incoming[i]
		if snap.OwnerUserId == localPlayer.UserId then
			table.insert(ownedUnits, snap)
		end
	end
	ClientState.SetUnits(ownedUnits)

	if ClientState.Mode == "UnitMove" and not ClientState.BagOpen then
		highlightedMoveUnitId = nil
		highlightSelectedUnit(ClientState.SelectedUnitId)
	end
end

--------------------------------------------------------------------------------
-- RENDERSTEPPED HOVER & SELECTION HIGHLIGHT LOOP
--------------------------------------------------------------------------------
RunService.RenderStepped:Connect(function()
	local mode = ClientState.Mode
	if ClientState.BagOpen then
		hoveredDeployAssemblyId = nil
		clearDeployBoxes()
		clearMoveBoxes()
		return
	end

	if mode == "UnitDeploy" then
		clearMoveBoxes()
		local hit = raycastFromCursor(300, false)
		if hit ~= nil and hit.Instance:IsA("BasePart") and hit.Instance:IsDescendantOf(assembliesFolder) then
			local part = hit.Instance
			local assemblyAttr = part:GetAttribute("AssemblyId")
			local ownerAttr = part:GetAttribute("OwnerUserId")
			local isDeployedAttr = part:GetAttribute("IsDeployedUnit")
			if
				typeof(assemblyAttr) == "string"
				and assemblyAttr ~= ""
				and ownerAttr == localPlayer.UserId
				and isDeployedAttr ~= true
			then
				hoveredDeployAssemblyId = assemblyAttr
				highlightDeployAssembly(assemblyAttr)
				return
			end
		end
		hoveredDeployAssemblyId = nil
		highlightDeployAssembly(nil)
		return
	end

	if mode == "UnitMove" then
		hoveredDeployAssemblyId = nil
		clearDeployBoxes()
		highlightSelectedUnit(ClientState.SelectedUnitId)
		return
	end

	hoveredDeployAssemblyId = nil
	clearDeployBoxes()
	clearMoveBoxes()
end)

--------------------------------------------------------------------------------
-- WORLD CLICK HANDLING (UnitDeploy & UnitMove)
--------------------------------------------------------------------------------
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
		return
	end
	if ClientState.BagOpen or isActionBusy then
		return
	end
	if input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end

	local mode = ClientState.Mode

	if mode == "UnitDeploy" then
		local assemblyId = hoveredDeployAssemblyId
		if assemblyId == nil then
			ClientState.ShowToast("Click one of your assemblies containing a Unit Core.", true)
			return
		end
		isActionBusy = true
		task.spawn(function()
			local ok, res = pcall(function()
				return DeployUnitRF:InvokeServer(assemblyId)
			end)
			isActionBusy = false
			if not ok then
				ClientState.ShowToast("Deploy unit request failed.", true)
			elseif typeof(res) == "table" then
				local r = res :: Types.UnitActionResult
				ClientState.ShowToast(r.Message, not r.Success)
				if r.Success then
					if r.UnitId ~= nil then
						ClientState.SetSelectedUnit(r.UnitId)
					end
					ClientState.SetMode("UnitMove")
				end
			end
		end)
		return
	end

	if mode == "UnitMove" then
		local unitId = ClientState.SelectedUnitId
		if unitId == nil then
			ClientState.ShowToast("No unit selected.", true)
			return
		end

		local hit = raycastFromCursor(500, true)
		if hit == nil then
			return
		end

		local targetPos = hit.Position
		spawnWaypointRing(targetPos)

		task.spawn(function()
			local ok, res = pcall(function()
				return CommandUnitMoveRF:InvokeServer(unitId, {
					X = targetPos.X,
					Y = targetPos.Y,
					Z = targetPos.Z,
				})
			end)
			if not ok then
				ClientState.ShowToast("Move command failed.", true)
			elseif typeof(res) == "table" then
				local r = res :: Types.UnitActionResult
				if not r.Success then
					ClientState.ShowToast(r.Message, true)
				end
			end
		end)
	end
end)

--------------------------------------------------------------------------------
-- STATE & SERVER SYNC
--------------------------------------------------------------------------------
ClientState.OnChanged(function(eventName: string)
	if eventName == "Mode" or eventName == "Bag" or eventName == "Selection" then
		if ClientState.Mode ~= "UnitDeploy" or ClientState.BagOpen then
			hoveredDeployAssemblyId = nil
			clearDeployBoxes()
		end
		if ClientState.Mode ~= "UnitMove" or ClientState.BagOpen then
			clearMoveBoxes()
		elseif ClientState.Mode == "UnitMove" and not ClientState.BagOpen then
			highlightedMoveUnitId = nil
			highlightSelectedUnit(ClientState.SelectedUnitId)
		end
	end
end)

UnitsUpdatedRE.OnClientEvent:Connect(function(rawList: unknown)
	applyUnitsList(rawList)
end)

task.spawn(function()
	local ok, res = pcall(function()
		return ListUnitsRF:InvokeServer()
	end)
	if ok then
		applyUnitsList(res)
	end
end)

-- Reference kingdomWorldFolder so Luau lint recognizes workspace dependency
local _ = kingdomWorldFolder

print("[War-Ever] UnitController 0.5.5 active")
