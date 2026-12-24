--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local sharedFolder = ReplicatedStorage:WaitForChild("Shared")
local Types = require(sharedFolder:WaitForChild("Types"))
local MaterialCatalog = require(sharedFolder:WaitForChild("MaterialCatalog"))
local ComponentCatalog = require(sharedFolder:WaitForChild("ComponentCatalog"))
local BuildCatalog = require(sharedFolder:WaitForChild("BuildCatalog"))
local StructuralValidator = require(sharedFolder:WaitForChild("StructuralValidator"))

local serverFolder = ServerScriptService:WaitForChild("Server")
local InventoryService = require(serverFolder:WaitForChild("InventoryService"))
local AssemblyRegistry = require(serverFolder:WaitForChild("AssemblyRegistry"))

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local saveBlueprintRemote = remotesFolder:WaitForChild("SaveBlueprint") :: RemoteFunction
local listBlueprintsRemote = remotesFolder:WaitForChild("ListBlueprints") :: RemoteFunction
local deleteBlueprintRemote = remotesFolder:WaitForChild("DeleteBlueprint") :: RemoteFunction
local stampBlueprintRemote = remotesFolder:WaitForChild("StampBlueprint") :: RemoteFunction
local blueprintsUpdatedRemote = remotesFolder:WaitForChild("BlueprintsUpdated") :: RemoteEvent

local MAX_BLUEPRINTS_PER_PLAYER = 12
local MAX_PARTS_PER_BLUEPRINT = 60
local MAX_NAME_LENGTH = 28
local STAMP_DEBOUNCE_SECONDS = 0.35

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

type StampCandidate = {
	PartId: string,
	Spec: Types.BlueprintPartSpec,
	WorldPos: Vector3,
	Size: Vector3,
	PartYaw: number,
	IsGrounded: boolean,
	MaxDurability: number,
}

local playerBlueprints: { [number]: { [string]: Types.BlueprintData } } = {}
local playerBlueprintCounter: { [number]: number } = {}
local lastStampTimes: { [number]: number } = {}

local function isFiniteNumber(v: unknown): boolean
	if typeof(v) ~= "number" then
		return false
	end
	return v == v and math.abs(v) ~= math.huge
end

local function parseVec3Data(raw: unknown): Vector3?
	if typeof(raw) ~= "table" then
		return nil
	end
	local tbl = raw :: { [unknown]: unknown }
	local x = tbl["X"]
	local y = tbl["Y"]
	local z = tbl["Z"]
	if not (isFiniteNumber(x) and isFiniteNumber(y) and isFiniteNumber(z)) then
		return nil
	end
	return Vector3.new(x :: number, y :: number, z :: number)
end

local function sanitizeBlueprintName(rawName: unknown, fallbackIndex: number): string
	if typeof(rawName) ~= "string" then
		return "Blueprint #" .. tostring(fallbackIndex)
	end
	local cleaned = string.gsub(rawName, "[%c]", "")
	cleaned = string.match(cleaned, "^%s*(.-)%s*$") or ""
	if #cleaned == 0 then
		return "Blueprint #" .. tostring(fallbackIndex)
	end
	if #cleaned > MAX_NAME_LENGTH then
		cleaned = string.sub(cleaned, 1, MAX_NAME_LENGTH)
	end
	return cleaned
end

local function getSortedBlueprints(userId: number): { Types.BlueprintData }
	local result: { Types.BlueprintData } = {}
	local map = playerBlueprints[userId]
	if map == nil then
		return result
	end
	for _, bp in pairs(map) do
		table.insert(result, bp)
	end
	table.sort(result, function(a: Types.BlueprintData, b: Types.BlueprintData): boolean
		return a.CreatedAt > b.CreatedAt
	end)
	return result
end

local function countBlueprints(userId: number): number
	local map = playerBlueprints[userId]
	if map == nil then
		return 0
	end
	local n = 0
	for _ in pairs(map) do
		n += 1
	end
	return n
end

local function getCharacterRootPosition(player: Player): Vector3?
	local character = player.Character
	if character == nil then
		return nil
	end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if hrp ~= nil and hrp:IsA("BasePart") then
		return hrp.Position
	end
	return nil
end

local function toInventoryMap(cost: { [Types.MaterialId]: number }): Types.InventoryMap
	local invMap: Types.InventoryMap = {}
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local amount = cost[matId]
		if amount ~= nil and amount > 0 then
			invMap[matId] = amount
		end
	end
	return invMap
end

-- SaveBlueprint(assemblyId: string, name: string)
saveBlueprintRemote.OnServerInvoke = function(player: Player, rawAssemblyId: unknown, rawName: unknown): Types.BlueprintActionResult
	if typeof(rawAssemblyId) ~= "string" or #rawAssemblyId == 0 then
		return { Success = false, Message = "Invalid assembly ID" }
	end

	local assembly = AssemblyRegistry.GetAssembly(rawAssemblyId)
	if assembly == nil then
		return { Success = false, Message = "Structure not found" }
	end

	if assembly.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You can only save your own structures" }
	end

	if countBlueprints(player.UserId) >= MAX_BLUEPRINTS_PER_PLAYER then
		return { Success = false, Message = "Blueprint limit reached (max 12)" }
	end

	local placedParts: { Types.PlacedPartData } = {}
	for _, partData in pairs(assembly.Parts) do
		table.insert(placedParts, partData)
	end

	if #placedParts == 0 then
		return { Success = false, Message = "Structure has no parts" }
	end
	if #placedParts > MAX_PARTS_PER_BLUEPRINT then
		return { Success = false, Message = "Structure exceeds max 60 parts per blueprint" }
	end

	local asmOrigin = BuildCatalog.DataToVec3(assembly.Origin)

	-- Compute normalized bottom-center anchor in world space
	local minX = math.huge
	local maxX = -math.huge
	local minZ = math.huge
	local maxZ = -math.huge
	local minBottomY = math.huge

	for i = 1, #placedParts do
		local p = placedParts[i]
		local worldPos = asmOrigin + BuildCatalog.DataToVec3(p.RelPos)
		local size = BuildCatalog.DataToVec3(p.Size)
		local halfX = size.X * 0.5
		local halfY = size.Y * 0.5
		local halfZ = size.Z * 0.5
		if worldPos.X - halfX < minX then
			minX = worldPos.X - halfX
		end
		if worldPos.X + halfX > maxX then
			maxX = worldPos.X + halfX
		end
		if worldPos.Z - halfZ < minZ then
			minZ = worldPos.Z - halfZ
		end
		if worldPos.Z + halfZ > maxZ then
			maxZ = worldPos.Z + halfZ
		end
		if worldPos.Y - halfY < minBottomY then
			minBottomY = worldPos.Y - halfY
		end
	end

	local anchor = Vector3.new((minX + maxX) * 0.5, minBottomY, (minZ + maxZ) * 0.5)

	local specs: { Types.BlueprintPartSpec } = {}
	local totalCost: { [Types.MaterialId]: number } = {}

	for i = 1, #placedParts do
		local p = placedParts[i]
		local worldPos = asmOrigin + BuildCatalog.DataToVec3(p.RelPos)
		local relPos = worldPos - anchor

		table.insert(specs, {
			ComponentId = p.ComponentId,
			MaterialId = p.MaterialId,
			RelPos = BuildCatalog.Vec3ToData(relPos),
			RelRot = { X = p.RelRot.X, Y = p.RelRot.Y, Z = p.RelRot.Z },
			Size = { X = p.Size.X, Y = p.Size.Y, Z = p.Size.Z },
		})

		local partCost = BuildCatalog.GetBuildCost(p.ComponentId, p.MaterialId)
		if partCost ~= nil then
			for j = 1, #ALL_MATERIAL_IDS do
				local matId: Types.MaterialId = ALL_MATERIAL_IDS[j]
				local amt = partCost[matId]
				if amt ~= nil and amt > 0 then
					local prev = totalCost[matId] or 0
					totalCost[matId] = prev + amt
				end
			end
		end
	end

	local nextNum = (playerBlueprintCounter[player.UserId] or 0) + 1
	playerBlueprintCounter[player.UserId] = nextNum

	local bpId = string.format("BP_%d_%d", player.UserId, nextNum)
	local finalName = sanitizeBlueprintName(rawName, nextNum)

	local bpData: Types.BlueprintData = {
		BlueprintId = bpId,
		Name = finalName,
		OwnerUserId = player.UserId,
		Kind = assembly.Kind,
		Parts = specs,
		TotalCost = totalCost,
		PartCount = #specs,
		CreatedAt = os.time(),
	}

	local userMap = playerBlueprints[player.UserId]
	if userMap == nil then
		userMap = {}
		playerBlueprints[player.UserId] = userMap
	end
	userMap[bpId] = bpData

	local sorted = getSortedBlueprints(player.UserId)
	blueprintsUpdatedRemote:FireClient(player, sorted)

	return {
		Success = true,
		Message = "Saved blueprint: " .. finalName,
		BlueprintId = bpId,
	}
end

-- ListBlueprints()
listBlueprintsRemote.OnServerInvoke = function(player: Player): { Types.BlueprintData }
	return getSortedBlueprints(player.UserId)
end

-- DeleteBlueprint(blueprintId: string)
deleteBlueprintRemote.OnServerInvoke = function(player: Player, rawBlueprintId: unknown): Types.BlueprintActionResult
	if typeof(rawBlueprintId) ~= "string" or #rawBlueprintId == 0 then
		return { Success = false, Message = "Invalid blueprint ID" }
	end

	local userMap = playerBlueprints[player.UserId]
	if userMap == nil or userMap[rawBlueprintId] == nil then
		return { Success = false, Message = "Blueprint not found" }
	end

	local deletedName = userMap[rawBlueprintId].Name
	userMap[rawBlueprintId] = nil

	local sorted = getSortedBlueprints(player.UserId)
	blueprintsUpdatedRemote:FireClient(player, sorted)

	return {
		Success = true,
		Message = "Deleted blueprint: " .. deletedName,
		BlueprintId = rawBlueprintId,
	}
end

-- StampBlueprint(payload: { BlueprintId: string, AnchorPos: Vec3Data, RotY: number })
stampBlueprintRemote.OnServerInvoke = function(player: Player, rawPayload: unknown): Types.BlueprintActionResult
	local now = os.clock()
	local lastTime = lastStampTimes[player.UserId] or 0
	if now - lastTime < STAMP_DEBOUNCE_SECONDS then
		return { Success = false, Message = "Please wait a moment before stamping again" }
	end
	lastStampTimes[player.UserId] = now

	if typeof(rawPayload) ~= "table" then
		return { Success = false, Message = "Invalid stamp payload" }
	end
	local payload = rawPayload :: { [unknown]: unknown }

	local bpIdRaw = payload["BlueprintId"]
	if typeof(bpIdRaw) ~= "string" or #bpIdRaw == 0 then
		return { Success = false, Message = "Invalid blueprint ID" }
	end

	local userMap = playerBlueprints[player.UserId]
	local bp: Types.BlueprintData? = if userMap ~= nil then userMap[bpIdRaw] else nil
	if bp == nil then
		return { Success = false, Message = "Blueprint not found" }
	end

	local anchorPos = parseVec3Data(payload["AnchorPos"]) or parseVec3Data(payload["WorldPos"])
	if anchorPos == nil then
		return { Success = false, Message = "Invalid stamp position" }
	end

	local rotRaw = payload["RotY"]
	if rotRaw == nil then
		rotRaw = payload["Yaw"]
	end
	if not isFiniteNumber(rotRaw) then
		return { Success = false, Message = "Invalid stamp rotation" }
	end
	local stampYaw = BuildCatalog.NormalizeYaw(rotRaw :: number)

	local rootPos = getCharacterRootPosition(player)
	if rootPos == nil or (anchorPos - rootPos).Magnitude > BuildCatalog.MaxPlaceDistance then
		return { Success = false, Message = "Too far away to stamp (max 40 studs)" }
	end

	-- Atomic pre-validation of all candidate parts
	local yawCF = CFrame.Angles(0, math.rad(stampYaw), 0)
	local candidates: { StampCandidate } = {}
	local adjacentSet: { [string]: boolean } = {}
	local adjacentIds: { string } = {}

	for i = 1, #bp.Parts do
		local spec = bp.Parts[i]
		local compDef = ComponentCatalog.TryGet(spec.ComponentId)
		if compDef == nil or not BuildCatalog.IsBuildableComponent(spec.ComponentId) then
			return { Success = false, Message = "Blueprint contains an invalid component" }
		end
		if not BuildCatalog.IsMaterialAllowedForComponent(spec.ComponentId, spec.MaterialId) then
			return { Success = false, Message = "Blueprint contains an invalid material" }
		end

		local matDef = MaterialCatalog.TryGet(spec.MaterialId)
		local maxDurability = if matDef ~= nil then matDef.Durability else 100

		local relPos = BuildCatalog.DataToVec3(spec.RelPos)
		local worldPos = anchorPos + yawCF:VectorToWorldSpace(relPos)
		local size = BuildCatalog.DataToVec3(spec.Size)
		local partYaw = BuildCatalog.NormalizeYaw(spec.RelRot.Y + stampYaw)

		if AssemblyRegistry.OverlapsExistingPart(worldPos, size, partYaw, nil) then
			return { Success = false, Message = "Cannot stamp here: overlaps an existing structure" }
		end

		if AssemblyRegistry.OverlapsAnyCharacter(worldPos, size, partYaw) then
			return { Success = false, Message = "Cannot stamp here: a player is in the way" }
		end

		local isGrounded = AssemblyRegistry.CheckIsGrounded(worldPos, size, partYaw)

		-- Collect adjacent existing assemblies so blueprints can stack on top of existing structures
		local nearby = AssemblyRegistry.FindAdjacentAssemblies(worldPos, size, partYaw)
		for j = 1, #nearby do
			local adjId = nearby[j]
			if not adjacentSet[adjId] then
				local adjAsm = AssemblyRegistry.GetAssembly(adjId)
				if adjAsm ~= nil then
					if adjAsm.OwnerUserId ~= player.UserId then
						return { Success = false, Message = "Cannot attach blueprint to another player's structure" }
					end
					adjacentSet[adjId] = true
					table.insert(adjacentIds, adjId)
				end
			end
		end

		table.insert(candidates, {
			PartId = AssemblyRegistry.NextPartId(),
			Spec = spec,
			WorldPos = worldPos,
			Size = size,
			PartYaw = partYaw,
			IsGrounded = isGrounded,
			MaxDurability = maxDurability,
		})
	end

	-- Structural validation against merged existing + new blueprint parts (all relative to anchorPos)
	local tempParts: { [string]: Types.PlacedPartData } = {}
	for i = 1, #adjacentIds do
		local adjAsm = AssemblyRegistry.GetAssembly(adjacentIds[i])
		if adjAsm ~= nil then
			local adjOrigin = BuildCatalog.DataToVec3(adjAsm.Origin)
			for pId, pData in pairs(adjAsm.Parts) do
				local existingWorldPos = adjOrigin + BuildCatalog.DataToVec3(pData.RelPos)
				tempParts[pId] = {
					PartId = pData.PartId,
					AssemblyId = "TEMP_STAMP_VALIDATE",
					ComponentId = pData.ComponentId,
					MaterialId = pData.MaterialId,
					RelPos = BuildCatalog.Vec3ToData(existingWorldPos - anchorPos),
					RelRot = { X = pData.RelRot.X, Y = pData.RelRot.Y, Z = pData.RelRot.Z },
					Size = { X = pData.Size.X, Y = pData.Size.Y, Z = pData.Size.Z },
					IsGrounded = pData.IsGrounded,
					CurrentDurability = pData.CurrentDurability,
					MaxDurability = pData.MaxDurability,
					OwnerUserId = pData.OwnerUserId,
				}
			end
		end
	end

	for i = 1, #candidates do
		local cand = candidates[i]
		tempParts[cand.PartId] = {
			PartId = cand.PartId,
			AssemblyId = "TEMP_STAMP_VALIDATE",
			ComponentId = cand.Spec.ComponentId,
			MaterialId = cand.Spec.MaterialId,
			RelPos = BuildCatalog.Vec3ToData(cand.WorldPos - anchorPos),
			RelRot = { X = cand.Spec.RelRot.X, Y = cand.PartYaw, Z = cand.Spec.RelRot.Z },
			Size = { X = cand.Size.X, Y = cand.Size.Y, Z = cand.Size.Z },
			IsGrounded = cand.IsGrounded,
			CurrentDurability = cand.MaxDurability,
			MaxDurability = cand.MaxDurability,
			OwnerUserId = player.UserId,
		}
	end

	local tempAssembly: Types.AssemblyData = {
		AssemblyId = "TEMP_STAMP_VALIDATE",
		OwnerUserId = player.UserId,
		Kind = bp.Kind,
		Name = bp.Name,
		Origin = BuildCatalog.Vec3ToData(anchorPos),
		Parts = tempParts,
	}

	local checkResult = StructuralValidator.ValidateAssembly(tempAssembly)
	if not checkResult.Stable then
		return {
			Success = false,
			Message = "Cannot stamp here: " .. (checkResult.Reason or "Unsupported structure"),
		}
	end

	-- Atomic material consumption
	local consumeMap = toInventoryMap(bp.TotalCost)
	if not InventoryService.HasMaterials(player, consumeMap) then
		return { Success = false, Message = "Not enough materials to stamp \"" .. bp.Name .. "\"" }
	end

	local consumed = InventoryService.ConsumeMaterials(player, consumeMap)
	if not consumed then
		return { Success = false, Message = "Failed to consume materials for blueprint" }
	end

	-- Attach to existing supporting assembly (merging if touching multiple) or create a new one
	local targetAssembly: Types.AssemblyData? = nil
	if #adjacentIds == 1 then
		targetAssembly = AssemblyRegistry.GetAssembly(adjacentIds[1])
	elseif #adjacentIds > 1 then
		local otherIds: { string } = {}
		for i = 2, #adjacentIds do
			table.insert(otherIds, adjacentIds[i])
		end
		targetAssembly = AssemblyRegistry.MergeAssemblies(adjacentIds[1], otherIds)
	end

	if targetAssembly == nil then
		targetAssembly = AssemblyRegistry.CreateAssembly(player.UserId, bp.Kind, anchorPos, bp.Name)
	end

	local finalAssembly = targetAssembly :: Types.AssemblyData
	local finalOrigin = BuildCatalog.DataToVec3(finalAssembly.Origin)

	for i = 1, #candidates do
		local cand = candidates[i]
		local partData: Types.PlacedPartData = {
			PartId = cand.PartId,
			AssemblyId = finalAssembly.AssemblyId,
			ComponentId = cand.Spec.ComponentId,
			MaterialId = cand.Spec.MaterialId,
			RelPos = BuildCatalog.Vec3ToData(cand.WorldPos - finalOrigin),
			RelRot = { X = cand.Spec.RelRot.X, Y = cand.PartYaw, Z = cand.Spec.RelRot.Z },
			Size = { X = cand.Size.X, Y = cand.Size.Y, Z = cand.Size.Z },
			IsGrounded = cand.IsGrounded,
			CurrentDurability = cand.MaxDurability,
			MaxDurability = cand.MaxDurability,
			OwnerUserId = player.UserId,
		}
		AssemblyRegistry.AddPartToAssembly(finalAssembly, partData, true)
	end
	AssemblyRegistry.BroadcastAssemblyUpdated(finalAssembly.AssemblyId)

	return {
		Success = true,
		Message = string.format("Stamped \"%s\" (%d parts)", bp.Name, #candidates),
		BlueprintId = bp.BlueprintId,
		AssemblyId = finalAssembly.AssemblyId,
		PlacedCount = #candidates,
	}
end

Players.PlayerRemoving:Connect(function(player: Player)
	playerBlueprints[player.UserId] = nil
	playerBlueprintCounter[player.UserId] = nil
	lastStampTimes[player.UserId] = nil
end)

print("[War-Ever] BlueprintService 0.4 active")