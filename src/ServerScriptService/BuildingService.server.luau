--!strict
-- src/ServerScriptService/BuildingService.server.luau
-- Server-authoritative single-part building and demolition handlers backed by AssemblyRegistry
-- for War-Ever (Prototype 0.4).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)
local StructuralValidator = require(ReplicatedStorage.Shared.StructuralValidator)
local InventoryService = require(ServerScriptService.Server.InventoryService)
local AssemblyRegistry = require(ServerScriptService.Server.AssemblyRegistry)

local PLACE_DEBOUNCE_SECONDS = 0.15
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
local ToastNotificationRemote = waitForRemoteEvent(remotesFolder, "ToastNotification")
local PlacePartRemote = waitForRemoteFunction(remotesFolder, "PlacePart")
local DemolishPartRemote = waitForRemoteFunction(remotesFolder, "DemolishPart")

local lastPlaceTime: { [Player]: number? } = {}

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) ~= math.huge
end

local function getAliveRootPart(player: Player): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end

	local humanoidInst: Instance? = character:FindFirstChildOfClass("Humanoid")
	if humanoidInst == nil or not humanoidInst:IsA("Humanoid") or humanoidInst.Health <= 0 then
		return nil
	end

	local rootInst: Instance? = character:FindFirstChild("HumanoidRootPart")
	if rootInst == nil or not rootInst:IsA("BasePart") then
		return nil
	end

	return rootInst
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

	local rootPart = getAliveRootPart(player)
	if rootPart == nil then
		return { Success = false, Message = "Character unavailable" }
	end

	if (rootPart.Position - worldPos).Magnitude > BuildCatalog.MaxPlaceDistance then
		return { Success = false, Message = "Too far away to build" }
	end

	-- 3. 15-degree OBB overlap guards via AssemblyRegistry.
	local compDef: Types.ComponentDef = ComponentCatalog.Get(componentId)

	if AssemblyRegistry.OverlapsAnyCharacter(worldPos, compDef.Size, rotY) then
		return { Success = false, Message = "Cannot place inside a player" }
	end

	if AssemblyRegistry.OverlapsExistingPart(worldPos, compDef.Size, rotY, nil) then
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
	local isGrounded = AssemblyRegistry.CheckIsGrounded(worldPos, compDef.Size, rotY)
	local touchingIds = AssemblyRegistry.FindAdjacentAssemblies(worldPos, compDef.Size, rotY)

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
		local primaryAsm: Types.AssemblyData? = AssemblyRegistry.GetAssembly(touchingIds[1])
		if primaryAsm == nil then
			return { Success = false, Message = "Target assembly unavailable" }
		end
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
		local secondaryIds: { string } = {}
		for i = 2, #touchingIds do
			table.insert(secondaryIds, touchingIds[i])
		end

		local tempMerged: Types.AssemblyData? =
			AssemblyRegistry.BuildTemporaryMergedAssembly(touchingIds[1], secondaryIds)
		if tempMerged == nil then
			return { Success = false, Message = "Target assembly unavailable" }
		end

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

	-- 7. Consume materials, commit assembly state, and spawn part via AssemblyRegistry.
	if not InventoryService.ConsumeMaterials(player, cost) then
		return { Success = false, Message = "Not enough materials" }
	end

	local assembly: Types.AssemblyData?
	if #touchingIds == 0 then
		assembly = AssemblyRegistry.CreateAssembly(player.UserId, "Structure", worldPos, nil)
	elseif #touchingIds == 1 then
		assembly = AssemblyRegistry.GetAssembly(touchingIds[1])
	else
		local secondaryIds: { string } = {}
		for i = 2, #touchingIds do
			table.insert(secondaryIds, touchingIds[i])
		end
		assembly = AssemblyRegistry.MergeAssemblies(touchingIds[1], secondaryIds)
	end

	if assembly == nil then
		return { Success = false, Message = "Failed to resolve target assembly" }
	end

	local partId = AssemblyRegistry.NextPartId()
	local relPos = worldPos - BuildCatalog.DataToVec3(assembly.Origin)
	local placedData = makePlacedPartData(
		partId,
		assembly.AssemblyId,
		componentId,
		materialId,
		relPos,
		rotY,
		compDef,
		matDef,
		isGrounded,
		player.UserId
	)

	AssemblyRegistry.AddPartToAssembly(assembly, placedData, false)

	-- 8. Return build confirmation.
	return {
		Success = true,
		Message = `Placed {compDef.DisplayName}`,
		PartId = partId,
		AssemblyId = assembly.AssemblyId,
		CollapsedCount = 0,
	}
end

DemolishPartRemote.OnServerInvoke = function(player: Player, rawPartId: unknown): Types.BuildActionResult
	-- 1. Validate part ID and registry entry.
	if typeof(rawPartId) ~= "string" then
		return { Success = false, Message = "Invalid part ID" }
	end

	local entry = AssemblyRegistry.GetPartEntry(rawPartId)
	if entry == nil then
		return { Success = false, Message = "Part not found" }
	end

	local assemblyId = entry.AssemblyId
	local assembly: Types.AssemblyData? = AssemblyRegistry.GetAssembly(assemblyId)
	if assembly == nil then
		return { Success = false, Message = "Assembly not found" }
	end

	local partData: Types.PlacedPartData? = assembly.Parts[rawPartId]
	if partData == nil then
		return { Success = false, Message = "Part record not found" }
	end

	-- 2. Enforce distance and ownership.
	local rootPart = getAliveRootPart(player)
	if rootPart == nil then
		return { Success = false, Message = "Character unavailable" }
	end

	if (rootPart.Position - entry.Instance.Position).Magnitude > BuildCatalog.MaxDemolishDistance then
		return { Success = false, Message = "Too far away to demolish" }
	end

	if partData.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You can only demolish your own structures" }
	end

	local compId: Types.ComponentId = partData.ComponentId
	local matId: Types.MaterialId = partData.MaterialId
	local compDef: Types.ComponentDef = ComponentCatalog.Get(compId)

	-- 3. Remove part, validate remaining structure, and collapse unsupported parts.
	local _, collapsedCount = AssemblyRegistry.RemovePartAndValidate(rawPartId)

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

	if collapsedCount > 0 then
		sendToast(player, `Structural collapse! {collapsedCount} unsupported part(s) fell.`)
	end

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

print("[War-Ever] BuildingService 0.4 active")