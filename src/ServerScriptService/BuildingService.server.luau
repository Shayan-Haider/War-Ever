--!strict
-- src/ServerScriptService/BuildingService.server.luau
-- Server-authoritative 3D building, 15-degree OBB overlap/grounding, assembly merging,
-- structural collapse with fast-fading non-queryable rubble, and demolition for War-Ever (Prototype 0.3.1).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)
local StructuralValidator = require(ReplicatedStorage.Shared.StructuralValidator)
local InventoryService = require(ServerScriptService.Server.InventoryService)

type PartIndexEntry = {
	AssemblyId: string,
	Instance: BasePart,
}

local PLACE_DEBOUNCE_SECONDS = 0.15
local OVERLAP_INSET = 0.25
local COLLAPSE_FADE_DURATION = 0.6
local COLLAPSE_TINT_COLOR = Color3.fromRGB(165, 55, 50)
local MID_AIR_MESSAGE = "Cannot place in mid-air — attach to ground or a support."
local ALL_MATERIAL_IDS: { Types.MaterialId } = MaterialCatalog.GetAllIds()

local function waitForFolder(parent: Instance, folderName: string): Folder
	local inst: Instance? = parent:WaitForChild(folderName, 15)
	if inst == nil or not inst:IsA("Folder") then
		error(`[War-Ever][BuildingService] Missing Folder '{folderName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteEvent(parent: Instance, remoteName: string): RemoteEvent
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteEvent") then
		error(`[War-Ever][BuildingService] Missing RemoteEvent '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteFunction(parent: Instance, remoteName: string): RemoteFunction
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteFunction") then
		error(`[War-Ever][BuildingService] Missing RemoteFunction '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local remotesFolder = waitForFolder(ReplicatedStorage, "Remotes")
local assembliesFolder = waitForFolder(Workspace, "Assemblies")
local kingdomWorldFolder = waitForFolder(Workspace, "KingdomWorld")

local ToastNotificationRemote = waitForRemoteEvent(remotesFolder, "ToastNotification")
local AssemblyUpdatedRemote = waitForRemoteEvent(remotesFolder, "AssemblyUpdated")
local PlacePartRemote = waitForRemoteFunction(remotesFolder, "PlacePart")
local DemolishPartRemote = waitForRemoteFunction(remotesFolder, "DemolishPart")

local Assemblies: { [string]: Types.AssemblyData } = {}
local AssemblyModels: { [string]: Model } = {}
local PartIndex: { [string]: PartIndexEntry } = {}
local lastPlaceTime: { [Player]: number? } = {}

local nextAssemblyCounter = 0
local nextPartCounter = 0
local rng = Random.new()

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) ~= math.huge
end

local function allocateAssemblyId(): string
	nextAssemblyCounter += 1
	return `ASM_{nextAssemblyCounter}`
end

local function allocatePartId(): string
	nextPartCounter += 1
	return `P_{nextPartCounter}`
end

local function countAssemblyParts(assembly: Types.AssemblyData): number
	local count = 0
	for _ in pairs(assembly.Parts) do
		count += 1
	end
	return count
end

local function getAliveCharacterAndRoot(player: Player): (Model?, BasePart?)
	local character = player.Character
	if character == nil then
		return nil, nil
	end

	local humanoidInst: Instance? = character:FindFirstChildOfClass("Humanoid")
	if humanoidInst == nil or not humanoidInst:IsA("Humanoid") or humanoidInst.Health <= 0 then
		return nil, nil
	end

	local rootInst: Instance? = character:FindFirstChild("HumanoidRootPart")
	if rootInst == nil or not rootInst:IsA("BasePart") then
		return nil, nil
	end

	return character, rootInst
end

local function extractPlacePayload(rawPayload: unknown): (unknown, unknown, unknown, unknown)
	if typeof(rawPayload) ~= "table" then
		return nil, nil, nil, nil
	end

	local payload = rawPayload :: { [unknown]: unknown }
	return payload["ComponentId"], payload["MaterialId"], payload["WorldPos"], payload["RotY"]
end

local function parseVec3Payload(rawVec: unknown): Vector3?
	if typeof(rawVec) ~= "table" then
		return nil
	end

	local vecTable = rawVec :: { [unknown]: unknown }
	local rawX: unknown = vecTable["X"]
	local rawY: unknown = vecTable["Y"]
	local rawZ: unknown = vecTable["Z"]

	if
		typeof(rawX) ~= "number"
		or typeof(rawY) ~= "number"
		or typeof(rawZ) ~= "number"
		or not isFiniteNumber(rawX)
		or not isFiniteNumber(rawY)
		or not isFiniteNumber(rawZ)
	then
		return nil
	end

	return Vector3.new(rawX, rawY, rawZ)
end

local function overlapsCharacter(character: Model, worldPos: Vector3, size: Vector3, rotY: number): boolean
	local charCFrame, charSize = character:GetBoundingBox()
	return BuildCatalog.OrientedBoxesOverlap(
		worldPos,
		size,
		rotY,
		charCFrame.Position,
		charSize,
		0,
		-OVERLAP_INSET
	)
end

local function overlapsExistingParts(worldPos: Vector3, size: Vector3, rotY: number): boolean
	for _, assembly in pairs(Assemblies) do
		local origin = BuildCatalog.DataToVec3(assembly.Origin)
		for _, partData in pairs(assembly.Parts) do
			local partCenter = origin + BuildCatalog.DataToVec3(partData.RelPos)
			local partSize = BuildCatalog.DataToVec3(partData.Size)
			if
				BuildCatalog.OrientedBoxesOverlap(
					worldPos,
					size,
					rotY,
					partCenter,
					partSize,
					partData.RelRot.Y,
					-OVERLAP_INSET
				)
			then
				return true
			end
		end
	end

	return false
end

local function checkIsGrounded(worldPos: Vector3, size: Vector3, rotY: number): boolean
	local filterList: { Instance } = { kingdomWorldFolder, Workspace.Terrain }
	local baseplate: Instance? = Workspace:FindFirstChild("Baseplate")
	if baseplate ~= nil then
		table.insert(filterList, baseplate)
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = filterList

	local bottomY = worldPos.Y - size.Y * 0.5
	local rayStartOffsetY = math.max(size.Y * 0.5, 1)
	local rayLength = size.Y + BuildCatalog.GroundContactTolerance + 2.5
	local rayDir = Vector3.new(0, -rayLength, 0)

	local rotCF = CFrame.Angles(0, math.rad(rotY), 0)
	local insetX = math.max(0, size.X * 0.5 - 0.25)
	local insetZ = math.max(0, size.Z * 0.5 - 0.25)

	local localOffsets: { Vector3 } = {
		Vector3.new(0, 0, 0),
		Vector3.new(insetX, 0, insetZ),
		Vector3.new(-insetX, 0, insetZ),
		Vector3.new(insetX, 0, -insetZ),
		Vector3.new(-insetX, 0, -insetZ),
	}

	for i = 1, #localOffsets do
		local worldOffset = rotCF:VectorToWorldSpace(localOffsets[i])
		local origin = Vector3.new(
			worldPos.X + worldOffset.X,
			worldPos.Y + rayStartOffsetY,
			worldPos.Z + worldOffset.Z
		)
		local hit = Workspace:Raycast(origin, rayDir, rayParams)
		if hit ~= nil then
			local gapBelowBottom = bottomY - hit.Position.Y
			if gapBelowBottom <= BuildCatalog.GroundContactTolerance then
				return true
			end
		end
	end

	return false
end

local function makePlacedPartData(
	partId: string,
	assemblyId: string,
	componentId: Types.ComponentId,
	materialId: Types.MaterialId,
	relPos: Vector3,
	rotY: number,
	compDef: Types.ComponentDef,
	matDef: Types.MaterialDef,
	isGrounded: boolean,
	ownerUserId: number
): Types.PlacedPartData
	local maxDurability = math.max(1, math.floor(matDef.Durability * compDef.BaseDurabilityMultiplier + 0.5))
	return {
		PartId = partId,
		AssemblyId = assemblyId,
		ComponentId = componentId,
		MaterialId = materialId,
		RelPos = BuildCatalog.Vec3ToData(relPos),
		RelRot = { X = 0, Y = rotY, Z = 0 },
		Size = BuildCatalog.Vec3ToData(compDef.Size),
		IsGrounded = isGrounded,
		CurrentDurability = maxDurability,
		MaxDurability = maxDurability,
		OwnerUserId = ownerUserId,
	}
end

local function findTouchingAssemblyIds(
	componentId: Types.ComponentId,
	materialId: Types.MaterialId,
	worldPos: Vector3,
	rotY: number,
	compDef: Types.ComponentDef,
	matDef: Types.MaterialDef,
	isGrounded: boolean,
	ownerUserId: number
): { string }
	local touchingIds: { string } = {}

	for assemblyId, assembly in pairs(Assemblies) do
		local originVec = BuildCatalog.DataToVec3(assembly.Origin)
		local candidateForAsm = makePlacedPartData(
			"__CANDIDATE__",
			assemblyId,
			componentId,
			materialId,
			worldPos - originVec,
			rotY,
			compDef,
			matDef,
			isGrounded,
			ownerUserId
		)

		for _, existingPart in pairs(assembly.Parts) do
			if StructuralValidator.ArePartsAdjacent(assembly.Origin, existingPart, candidateForAsm) then
				table.insert(touchingIds, assemblyId)
				break
			end
		end
	end

	table.sort(touchingIds)
	return touchingIds
end

local function buildTemporaryMergedAssembly(touchingIds: { string }): Types.AssemblyData
	local primaryId = touchingIds[1]
	local primaryAsm = Assemblies[primaryId]
	local primaryOrigin = BuildCatalog.DataToVec3(primaryAsm.Origin)

	local mergedParts: { [string]: Types.PlacedPartData } = {}
	for partId, partData in pairs(primaryAsm.Parts) do
		mergedParts[partId] = partData
	end

	for i = 2, #touchingIds do
		local secondaryAsm = Assemblies[touchingIds[i]]
		local secondaryOrigin = BuildCatalog.DataToVec3(secondaryAsm.Origin)
		local deltaOrigin = secondaryOrigin - primaryOrigin

		for partId, partData in pairs(secondaryAsm.Parts) do
			local adjustedRelPos = BuildCatalog.DataToVec3(partData.RelPos) + deltaOrigin
			mergedParts[partId] = {
				PartId = partData.PartId,
				AssemblyId = primaryId,
				ComponentId = partData.ComponentId,
				MaterialId = partData.MaterialId,
				RelPos = BuildCatalog.Vec3ToData(adjustedRelPos),
				RelRot = partData.RelRot,
				Size = partData.Size,
				IsGrounded = partData.IsGrounded,
				CurrentDurability = partData.CurrentDurability,
				MaxDurability = partData.MaxDurability,
				OwnerUserId = partData.OwnerUserId,
			}
		end
	end

	return {
		AssemblyId = primaryAsm.AssemblyId,
		Name = primaryAsm.Name,
		Kind = primaryAsm.Kind,
		OwnerUserId = primaryAsm.OwnerUserId,
		Origin = primaryAsm.Origin,
		Parts = mergedParts,
	}
end

local function commitAssemblyMerge(touchingIds: { string }): ()
	if #touchingIds < 2 then
		return
	end

	local primaryId = touchingIds[1]
	local primaryAsm = Assemblies[primaryId]
	local primaryModel: Model? = AssemblyModels[primaryId]
	local primaryOrigin = BuildCatalog.DataToVec3(primaryAsm.Origin)

	for i = 2, #touchingIds do
		local secondaryId = touchingIds[i]
		local secondaryAsm = Assemblies[secondaryId]
		local secondaryModel: Model? = AssemblyModels[secondaryId]
		local secondaryOrigin = BuildCatalog.DataToVec3(secondaryAsm.Origin)
		local deltaOrigin = secondaryOrigin - primaryOrigin

		for partId, partData in pairs(secondaryAsm.Parts) do
			local adjustedRelPos = BuildCatalog.DataToVec3(partData.RelPos) + deltaOrigin
			partData.AssemblyId = primaryId
			partData.RelPos = BuildCatalog.Vec3ToData(adjustedRelPos)
			primaryAsm.Parts[partId] = partData

			local indexEntry: PartIndexEntry? = PartIndex[partId]
			if indexEntry ~= nil then
				indexEntry.AssemblyId = primaryId
				indexEntry.Instance:SetAttribute("AssemblyId", primaryId)
				if primaryModel ~= nil then
					indexEntry.Instance.Parent = primaryModel
				end
			end
		end

		Assemblies[secondaryId] = nil
		AssemblyModels[secondaryId] = nil
		if secondaryModel ~= nil then
			secondaryModel:Destroy()
		end
	end
end

local function ensureAssemblyModel(assemblyId: string): Model
	local existing: Model? = AssemblyModels[assemblyId]
	if existing ~= nil and existing.Parent ~= nil then
		return existing
	end

	local model = Instance.new("Model")
	model.Name = assemblyId
	model.Parent = assembliesFolder
	AssemblyModels[assemblyId] = model
	return model
end

local function spawnPlacedPartInstance(
	assemblyModel: Model,
	partData: Types.PlacedPartData,
	worldPos: Vector3,
	rotY: number,
	compDef: Types.ComponentDef,
	matDef: Types.MaterialDef
): BasePart
	local part = Instance.new("Part")
	part.Name = partData.PartId
	part.Shape = compDef.Shape
	part.Size = compDef.Size
	part.Color = matDef.Color
	part.Material = matDef.RobloxMaterial
	part.Anchored = true
	part.CanCollide = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CFrame = CFrame.new(worldPos) * CFrame.Angles(0, math.rad(rotY), 0)

	part:SetAttribute("PartId", partData.PartId)
	part:SetAttribute("AssemblyId", partData.AssemblyId)
	part:SetAttribute("ComponentId", partData.ComponentId)
	part:SetAttribute("MaterialId", partData.MaterialId)
	part:SetAttribute("OwnerUserId", partData.OwnerUserId)

	part.Parent = assemblyModel
	return part
end

local function sendToast(player: Player, message: string): ()
	if player.Parent == Players then
		ToastNotificationRemote:FireClient(player, message)
	end
end

PlacePartRemote.OnServerInvoke = function(player: Player, rawPayload: unknown): Types.BuildActionResult
	-- 1. Validate payload structure and types.
	local compRaw, matRaw, posRaw, rotRaw = extractPlacePayload(rawPayload)
	local componentId: Types.ComponentId? = BuildCatalog.TryGetBuildableComponent(compRaw)
	if componentId == nil then
		return { Success = false, Message = "Invalid building component" }
	end

	if typeof(matRaw) ~= "string" then
		return { Success = false, Message = "Invalid material" }
	end
	local matDef: Types.MaterialDef? = MaterialCatalog.TryGet(matRaw)
	if matDef == nil then
		return { Success = false, Message = "Unknown material" }
	end
	local materialId: Types.MaterialId = matDef.Id

	if not BuildCatalog.IsMaterialAllowedForComponent(componentId, materialId) then
		return { Success = false, Message = "Material is not allowed for this component" }
	end

	local worldPos = parseVec3Payload(posRaw)
	if worldPos == nil then
		return { Success = false, Message = "Invalid placement position" }
	end

	if typeof(rotRaw) ~= "number" or not isFiniteNumber(rotRaw) then
		return { Success = false, Message = "Invalid rotation" }
	end
	local rotY = BuildCatalog.NormalizeYaw(rotRaw)

	-- 2. Enforce debounce and player range.
	local now = os.clock()
	local prevTime: number? = lastPlaceTime[player]
	if prevTime ~= nil and (now - prevTime) < PLACE_DEBOUNCE_SECONDS then
		return { Success = false, Message = "Placing too fast" }
	end
	lastPlaceTime[player] = now

	local character, rootPart = getAliveCharacterAndRoot(player)
	if character == nil or rootPart == nil then
		return { Success = false, Message = "Character unavailable" }
	end

	if (rootPart.Position - worldPos).Magnitude > BuildCatalog.MaxPlaceDistance then
		return { Success = false, Message = "Too far away to build" }
	end

	-- 3. 15-degree OBB overlap guards (character + existing parts with flush-snapping inset).
	local compDef: Types.ComponentDef = ComponentCatalog.Get(componentId)

	if overlapsCharacter(character, worldPos, compDef.Size, rotY) then
		return { Success = false, Message = "Cannot place inside your character" }
	end

	if overlapsExistingParts(worldPos, compDef.Size, rotY) then
		return { Success = false, Message = "Space is already occupied" }
	end

	-- 4. Inventory affordability check.
	local cost = BuildCatalog.GetBuildCost(componentId, materialId)
	if cost == nil then
		return { Success = false, Message = "Invalid build cost" }
	end
	if not InventoryService.HasMaterials(player, cost) then
		return { Success = false, Message = "Not enough materials" }
	end

	-- 5. Grounded detection, assembly attachment/merging, and structural validation.
	local isGrounded = checkIsGrounded(worldPos, compDef.Size, rotY)
	local touchingIds = findTouchingAssemblyIds(
		componentId,
		materialId,
		worldPos,
		rotY,
		compDef,
		matDef,
		isGrounded,
		player.UserId
	)

	local checkResult: Types.StructuralCheckResult
	if #touchingIds == 0 then
		if not isGrounded then
			return { Success = false, Message = MID_AIR_MESSAGE }
		end

		local tempOrigin = BuildCatalog.Vec3ToData(worldPos)
		local tempCandidate = makePlacedPartData(
			"__CANDIDATE__",
			"__NEW__",
			componentId,
			materialId,
			Vector3.zero,
			rotY,
			compDef,
			matDef,
			true,
			player.UserId
		)
		local tempAssembly: Types.AssemblyData = {
			AssemblyId = "__NEW__",
			Name = "Structure",
			Kind = "Structure",
			OwnerUserId = player.UserId,
			Origin = tempOrigin,
			Parts = {
				__CANDIDATE__ = tempCandidate,
			},
		}
		checkResult = StructuralValidator.ValidateAssembly(tempAssembly)
	elseif #touchingIds == 1 then
		local primaryAsm = Assemblies[touchingIds[1]]
		local relPos = worldPos - BuildCatalog.DataToVec3(primaryAsm.Origin)
		local tempCandidate = makePlacedPartData(
			"__CANDIDATE__",
			primaryAsm.AssemblyId,
			componentId,
			materialId,
			relPos,
			rotY,
			compDef,
			matDef,
			isGrounded,
			player.UserId
		)
		checkResult = StructuralValidator.WouldPartBeSupported(primaryAsm, tempCandidate)
	else
		local tempMerged = buildTemporaryMergedAssembly(touchingIds)
		local relPos = worldPos - BuildCatalog.DataToVec3(tempMerged.Origin)
		local tempCandidate = makePlacedPartData(
			"__CANDIDATE__",
			tempMerged.AssemblyId,
			componentId,
			materialId,
			relPos,
			rotY,
			compDef,
			matDef,
			isGrounded,
			player.UserId
		)
		checkResult = StructuralValidator.WouldPartBeSupported(tempMerged, tempCandidate)
	end

	-- 6. Reject unstable placements before consuming materials.
	if not checkResult.Stable then
		return {
			Success = false,
			Message = checkResult.Reason or "Placement is not structurally supported",
		}
	end

	-- 7. Consume materials, commit assembly state, and spawn part.
	if not InventoryService.ConsumeMaterials(player, cost) then
		return { Success = false, Message = "Not enough materials" }
	end

	local assemblyId: string
	local assembly: Types.AssemblyData

	if #touchingIds == 0 then
		assemblyId = allocateAssemblyId()
		assembly = {
			AssemblyId = assemblyId,
			Name = `Structure {assemblyId}`,
			Kind = "Structure",
			OwnerUserId = player.UserId,
			Origin = BuildCatalog.Vec3ToData(worldPos),
			Parts = {},
		}
		Assemblies[assemblyId] = assembly
	else
		if #touchingIds >= 2 then
			commitAssemblyMerge(touchingIds)
		end
		assemblyId = touchingIds[1]
		assembly = Assemblies[assemblyId]
	end

	local partId = allocatePartId()
	local relPos = worldPos - BuildCatalog.DataToVec3(assembly.Origin)
	local placedData = makePlacedPartData(
		partId,
		assemblyId,
		componentId,
		materialId,
		relPos,
		rotY,
		compDef,
		matDef,
		isGrounded,
		player.UserId
	)

	assembly.Parts[partId] = placedData

	local assemblyModel = ensureAssemblyModel(assemblyId)
	local partInstance = spawnPlacedPartInstance(assemblyModel, placedData, worldPos, rotY, compDef, matDef)
	PartIndex[partId] = {
		AssemblyId = assemblyId,
		Instance = partInstance,
	}

	AssemblyUpdatedRemote:FireAllClients(assemblyId, countAssemblyParts(assembly))

	-- 8. Return build confirmation.
	return {
		Success = true,
		Message = `Placed {compDef.DisplayName}`,
		PartId = partId,
		AssemblyId = assemblyId,
		CollapsedCount = 0,
	}
end

DemolishPartRemote.OnServerInvoke = function(player: Player, rawPartId: unknown): Types.BuildActionResult
	-- 1. Validate part ID and registry entry.
	if typeof(rawPartId) ~= "string" then
		return { Success = false, Message = "Invalid part ID" }
	end

	local entry: PartIndexEntry? = PartIndex[rawPartId]
	if entry == nil then
		return { Success = false, Message = "Part not found" }
	end

	local assemblyId = entry.AssemblyId
	local assembly: Types.AssemblyData? = Assemblies[assemblyId]
	if assembly == nil then
		PartIndex[rawPartId] = nil
		return { Success = false, Message = "Assembly not found" }
	end

	local partData: Types.PlacedPartData? = assembly.Parts[rawPartId]
	if partData == nil then
		PartIndex[rawPartId] = nil
		return { Success = false, Message = "Part record not found" }
	end

	-- 2. Enforce distance and ownership.
	local _, rootPart = getAliveCharacterAndRoot(player)
	if rootPart == nil then
		return { Success = false, Message = "Character unavailable" }
	end

	if (rootPart.Position - entry.Instance.Position).Magnitude > BuildCatalog.MaxDemolishDistance then
		return { Success = false, Message = "Too far away to demolish" }
	end

	if partData.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You can only demolish your own structures" }
	end

	-- 3. Remove demolished part from state and Workspace.
	local compId: Types.ComponentId = partData.ComponentId
	local matId: Types.MaterialId = partData.MaterialId
	local compDef: Types.ComponentDef = ComponentCatalog.Get(compId)

	assembly.Parts[rawPartId] = nil
	PartIndex[rawPartId] = nil
	entry.Instance:Destroy()

	-- 4. Refund 75% materials (gracefully ignoring carry-cap overflow).
	local refund = BuildCatalog.GetDemolishRefund(compId, matId)
	if refund ~= nil then
		for i = 1, #ALL_MATERIAL_IDS do
			local candidateMatId: Types.MaterialId = ALL_MATERIAL_IDS[i]
			local refundAmount: number? = refund[candidateMatId]
			if refundAmount ~= nil and refundAmount > 0 then
				InventoryService.AddMaterial(player, candidateMatId, refundAmount)
			end
		end
	end

	-- 5. Validate remaining assembly and collapse any unsupported parts.
	local checkResult = StructuralValidator.ValidateAssembly(assembly)
	local collapsedCount = 0
	local cleanupDelay = BuildCatalog.CollapseCleanupSeconds
	local fadeDelay = math.max(0, cleanupDelay - COLLAPSE_FADE_DURATION)

	for i = 1, #checkResult.UnsupportedPartIds do
		local unsupportedId = checkResult.UnsupportedPartIds[i]
		assembly.Parts[unsupportedId] = nil

		local collapsingEntry: PartIndexEntry? = PartIndex[unsupportedId]
		PartIndex[unsupportedId] = nil

		if collapsingEntry ~= nil then
			collapsedCount += 1
			local fallingPart = collapsingEntry.Instance
			fallingPart:SetAttribute("PartId", nil)
			fallingPart:SetAttribute("AssemblyId", nil)
			fallingPart.CanQuery = false
			fallingPart.Parent = assembliesFolder
			fallingPart.Anchored = false
			fallingPart.CanCollide = true
			fallingPart.Color = fallingPart.Color:Lerp(COLLAPSE_TINT_COLOR, 0.35)
			fallingPart.AssemblyLinearVelocity = Vector3.new(
				rng:NextNumber(-4, 4),
				rng:NextNumber(1.5, 4),
				rng:NextNumber(-4, 4)
			)

			task.delay(fadeDelay, function()
				if fallingPart:IsDescendantOf(game) then
					local fadeTween = TweenService:Create(
						fallingPart,
						TweenInfo.new(COLLAPSE_FADE_DURATION, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
						{ Transparency = 1 }
					)
					fadeTween:Play()
				end
			end)

			task.delay(cleanupDelay, function()
				if fallingPart:IsDescendantOf(game) then
					fallingPart:Destroy()
				end
			end)
		end
	end

	local remainingCount = countAssemblyParts(assembly)
	if remainingCount == 0 then
		Assemblies[assemblyId] = nil
		local emptyModel: Model? = AssemblyModels[assemblyId]
		AssemblyModels[assemblyId] = nil
		if emptyModel ~= nil then
			emptyModel:Destroy()
		end
	end

	if collapsedCount > 0 then
		sendToast(player, `Structural collapse! {collapsedCount} unsupported part(s) fell.`)
	end

	AssemblyUpdatedRemote:FireAllClients(assemblyId, remainingCount)

	-- 6. Return demolition result.
	local message = if collapsedCount > 0
		then `Demolished {compDef.DisplayName} ({collapsedCount} collapsed)`
		else `Demolished {compDef.DisplayName}`

	return {
		Success = true,
		Message = message,
		PartId = rawPartId,
		AssemblyId = assemblyId,
		CollapsedCount = collapsedCount,
	}
end

Players.PlayerRemoving:Connect(function(player: Player)
	lastPlaceTime[player] = nil
end)

print("[War-Ever] BuildingService 0.3 active")