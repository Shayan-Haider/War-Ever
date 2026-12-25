--!strict
-- src/ServerScriptService/UnitService.server.luau
-- Authoritative modular unit deployment, cargo transfer, and kinematic Heartbeat movement (Prototype 0.5).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local sharedFolder = ReplicatedStorage:WaitForChild("Shared")
local Types = require(sharedFolder:WaitForChild("Types"))
local MaterialCatalog = require(sharedFolder:WaitForChild("MaterialCatalog"))
local BuildCatalog = require(sharedFolder:WaitForChild("BuildCatalog"))
local UnitStatsCalculator = require(sharedFolder:WaitForChild("UnitStatsCalculator"))

local serverFolder = ServerScriptService:WaitForChild("Server")
local InventoryService = require(serverFolder:WaitForChild("InventoryService"))
local AssemblyRegistry = require(serverFolder:WaitForChild("AssemblyRegistry"))

local remotesFolder = ReplicatedStorage:WaitForChild("Remotes")
local deployUnitRemote = remotesFolder:WaitForChild("DeployUnit") :: RemoteFunction
local recallUnitRemote = remotesFolder:WaitForChild("RecallUnit") :: RemoteFunction
local commandUnitMoveRemote = remotesFolder:WaitForChild("CommandUnitMove") :: RemoteFunction
local transferUnitCargoRemote = remotesFolder:WaitForChild("TransferUnitCargo") :: RemoteFunction
local listUnitsRemote = remotesFolder:WaitForChild("ListUnits") :: RemoteFunction
local unitsUpdatedRemote = remotesFolder:WaitForChild("UnitsUpdated") :: RemoteEvent
local toastNotificationRemote = remotesFolder:WaitForChild("ToastNotification") :: RemoteEvent

local assembliesFolder = Workspace:WaitForChild("Assemblies")
local kingdomWorldFolder = Workspace:WaitForChild("KingdomWorld")
local resourceNodesFolder = Workspace:WaitForChild("ResourceNodes")

local MAX_DEPLOYED_UNITS_PER_PLAYER = 6
local MOVE_CMD_DEBOUNCE_SECONDS = 0.15
local MAX_WAYPOINT_DISTANCE = 220
local MAX_CARGO_INTERACT_DISTANCE = 28
local MAP_BOUND_LIMIT = 480
local ARRIVAL_THRESHOLD = 1.5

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

type LocalPartOffset = {
	RelPos: Vector3,
	BaseYaw: number,
	Size: Vector3,
}

type LiveUnitState = {
	UnitId: string,
	AssemblyId: string,
	OwnerUserId: number,
	Name: string,
	AnchorPos: Vector3,
	Yaw: number,
	LocalOffsets: { [string]: LocalPartOffset },
	TargetPos: Vector3?,
	Cargo: Types.InventoryMap,
	BoundingRadius: number,
}

local ActiveUnits: { [string]: LiveUnitState } = {}
local lastMoveCmdTimes: { [number]: number } = {}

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

local function tryParseMaterialId(raw: unknown): Types.MaterialId?
	if raw == "WoodLog" then
		return "WoodLog"
	elseif raw == "WoodPlank" then
		return "WoodPlank"
	elseif raw == "Stone" then
		return "Stone"
	elseif raw == "StoneBlock" then
		return "StoneBlock"
	elseif raw == "ClayBrick" then
		return "ClayBrick"
	elseif raw == "IronOre" then
		return "IronOre"
	elseif raw == "Coal" then
		return "Coal"
	elseif raw == "IronIngot" then
		return "IronIngot"
	end
	return nil
end

local function createEmptyCargo(): Types.InventoryMap
	local cargo: Types.InventoryMap = {}
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		cargo[matId] = 0
	end
	return cargo
end

local function cloneCargo(cargo: Types.InventoryMap): Types.InventoryMap
	local copy: Types.InventoryMap = {}
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local amt: number? = cargo[matId]
		copy[matId] = if amt ~= nil then amt else 0
	end
	return copy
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

local function countPlayerUnits(userId: number): number
	local count = 0
	for _, unit in pairs(ActiveUnits) do
		if unit.OwnerUserId == userId then
			count += 1
		end
	end
	return count
end

local function buildUnitSnapshot(unit: LiveUnitState): Types.UnitSnapshot?
	local assembly = AssemblyRegistry.GetAssembly(unit.AssemblyId)
	if assembly == nil then
		return nil
	end
	local stats = UnitStatsCalculator.ComputeStats(assembly, unit.Cargo)
	local targetData: Types.Vec3Data? = if unit.TargetPos ~= nil
		then BuildCatalog.Vec3ToData(unit.TargetPos)
		else nil

	return {
		UnitId = unit.UnitId,
		AssemblyId = unit.AssemblyId,
		Name = unit.Name,
		OwnerUserId = unit.OwnerUserId,
		Position = BuildCatalog.Vec3ToData(unit.AnchorPos),
		Yaw = unit.Yaw,
		IsMoving = unit.TargetPos ~= nil,
		TargetPos = targetData,
		Cargo = cloneCargo(unit.Cargo),
		Stats = stats,
	}
end

local function getPlayerUnitSnapshots(userId: number): { Types.UnitSnapshot }
	local snapshots: { Types.UnitSnapshot } = {}
	for _, unit in pairs(ActiveUnits) do
		if unit.OwnerUserId == userId then
			local snap = buildUnitSnapshot(unit)
			if snap ~= nil then
				table.insert(snapshots, snap)
			end
		end
	end
	table.sort(snapshots, function(a: Types.UnitSnapshot, b: Types.UnitSnapshot): boolean
		return a.UnitId < b.UnitId
	end)
	return snapshots
end

local function broadcastUnitsToOwner(userId: number)
	local owner: Player? = Players:GetPlayerByUserId(userId)
	if owner ~= nil then
		unitsUpdatedRemote:FireClient(owner, getPlayerUnitSnapshots(userId))
	end
end

local function setDeployedAttributes(assembly: Types.AssemblyData, deployed: boolean)
	local attrVal: boolean? = if deployed then true else nil
	local asmModel: Instance? = assembliesFolder:FindFirstChild(assembly.AssemblyId)
	if asmModel ~= nil then
		asmModel:SetAttribute("IsDeployedUnit", attrVal)
	end
	for partId in pairs(assembly.Parts) do
		local entry = AssemblyRegistry.GetPartEntry(partId)
		if entry ~= nil then
			entry.Instance:SetAttribute("IsDeployedUnit", attrVal)
		end
	end
end

local function shortestAngleDelta(fromDeg: number, toDeg: number): number
	return ((toDeg - fromDeg + 180) % 360) - 180
end

local function getGroundTargets(): { Instance }
	local targets: { Instance } = { kingdomWorldFolder, Workspace.Terrain }
	local baseplate = Workspace:FindFirstChild("Baseplate")
	if baseplate ~= nil then
		table.insert(targets, baseplate)
	end
	return targets
end

local function getObstacleTargets(excludeAssemblyId: string): { Instance }
	local targets: { Instance } = { resourceNodesFolder }
	for _, child in ipairs(assembliesFolder:GetChildren()) do
		if child.Name ~= excludeAssemblyId then
			table.insert(targets, child)
		end
	end
	return targets
end

-- 1. DeployUnit(assemblyId: string)
deployUnitRemote.OnServerInvoke = function(player: Player, rawAssemblyId: unknown): Types.UnitActionResult
	if typeof(rawAssemblyId) ~= "string" or #rawAssemblyId == 0 then
		return { Success = false, Message = "Invalid assembly ID" }
	end

	local assembly = AssemblyRegistry.GetAssembly(rawAssemblyId)
	if assembly == nil then
		return { Success = false, Message = "Assembly not found" }
	end

	if assembly.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You can only deploy your own assemblies" }
	end

	if ActiveUnits[assembly.AssemblyId] ~= nil then
		return { Success = false, Message = "Assembly is already deployed as a unit" }
	end

	if countPlayerUnits(player.UserId) >= MAX_DEPLOYED_UNITS_PER_PLAYER then
		return { Success = false, Message = "Unit limit reached (max 6 deployed units)" }
	end

	local initialStats = UnitStatsCalculator.ComputeStats(assembly, nil)
	if initialStats.CoreCount < 1 then
		return { Success = false, Message = "Assembly must contain at least one Unit Core" }
	end

	-- Compute bottom-center anchor and horizontal footprint radius
	local asmOrigin = BuildCatalog.DataToVec3(assembly.Origin)
	local minX = math.huge
	local maxX = -math.huge
	local minZ = math.huge
	local maxZ = -math.huge
	local minBottomY = math.huge

	for _, partData in pairs(assembly.Parts) do
		local entry = AssemblyRegistry.GetPartEntry(partData.PartId)
		local worldPos = if entry ~= nil
			then entry.Instance.Position
			else (asmOrigin + BuildCatalog.DataToVec3(partData.RelPos))
		local size = BuildCatalog.DataToVec3(partData.Size)
		local hx = size.X * 0.5
		local hy = size.Y * 0.5
		local hz = size.Z * 0.5
		if worldPos.X - hx < minX then
			minX = worldPos.X - hx
		end
		if worldPos.X + hx > maxX then
			maxX = worldPos.X + hx
		end
		if worldPos.Z - hz < minZ then
			minZ = worldPos.Z - hz
		end
		if worldPos.Z + hz > maxZ then
			maxZ = worldPos.Z + hz
		end
		if worldPos.Y - hy < minBottomY then
			minBottomY = worldPos.Y - hy
		end
	end

	local anchorPos = Vector3.new((minX + maxX) * 0.5, minBottomY, (minZ + maxZ) * 0.5)
	local halfSpanX = (maxX - minX) * 0.5
	local halfSpanZ = (maxZ - minZ) * 0.5
	local boundingRadius = math.max(2, math.sqrt(halfSpanX * halfSpanX + halfSpanZ * halfSpanZ))

	local localOffsets: { [string]: LocalPartOffset } = {}
	for partId, partData in pairs(assembly.Parts) do
		local entry = AssemblyRegistry.GetPartEntry(partId)
		local worldPos = if entry ~= nil
			then entry.Instance.Position
			else (asmOrigin + BuildCatalog.DataToVec3(partData.RelPos))
		local baseYaw = partData.RelRot.Y
		if entry ~= nil then
			local _, ry, _ = entry.Instance.CFrame:ToEulerAnglesYXZ()
			baseYaw = math.deg(ry)
			entry.Instance.Anchored = true
		end
		localOffsets[partId] = {
			RelPos = worldPos - anchorPos,
			BaseYaw = baseYaw,
			Size = BuildCatalog.DataToVec3(partData.Size),
		}
	end

	assembly.Kind = "Unit"
	assembly.Origin = BuildCatalog.Vec3ToData(anchorPos)
	setDeployedAttributes(assembly, true)

	local unitName = if #assembly.Name > 0 then assembly.Name else ("Unit " .. assembly.AssemblyId)
	local unitState: LiveUnitState = {
		UnitId = assembly.AssemblyId,
		AssemblyId = assembly.AssemblyId,
		OwnerUserId = player.UserId,
		Name = unitName,
		AnchorPos = anchorPos,
		Yaw = 0,
		LocalOffsets = localOffsets,
		TargetPos = nil,
		Cargo = createEmptyCargo(),
		BoundingRadius = boundingRadius,
	}

	ActiveUnits[assembly.AssemblyId] = unitState
	broadcastUnitsToOwner(player.UserId)

	local snapshot = buildUnitSnapshot(unitState)
	return {
		Success = true,
		Message = "Deployed unit: " .. unitName .. " (" .. initialStats.StatusNote .. ")",
		UnitId = assembly.AssemblyId,
		Snapshot = snapshot,
	}
end

-- 2. RecallUnit(unitId: string)
recallUnitRemote.OnServerInvoke = function(player: Player, rawUnitId: unknown): Types.UnitActionResult
	if typeof(rawUnitId) ~= "string" or #rawUnitId == 0 then
		return { Success = false, Message = "Invalid unit ID" }
	end

	local unit: LiveUnitState? = ActiveUnits[rawUnitId]
	if unit == nil then
		return { Success = false, Message = "Unit not found" }
	end

	if unit.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You do not own this unit" }
	end

	unit.TargetPos = nil

	if UnitStatsCalculator.ComputeCargoWeight(unit.Cargo) > 0 then
		return { Success = false, Message = "Unload all unit cargo before recalling" }
	end

	local assembly = AssemblyRegistry.GetAssembly(unit.AssemblyId)
	if assembly ~= nil then
		assembly.Origin = BuildCatalog.Vec3ToData(unit.AnchorPos)
		for partId, partData in pairs(assembly.Parts) do
			local entry = AssemblyRegistry.GetPartEntry(partId)
			if entry ~= nil then
				local livePos = entry.Instance.Position
				local _, ry, _ = entry.Instance.CFrame:ToEulerAnglesYXZ()
				local rotYDeg = BuildCatalog.NormalizeYaw(math.deg(ry))
				local size = BuildCatalog.DataToVec3(partData.Size)
				partData.RelPos = BuildCatalog.Vec3ToData(livePos - unit.AnchorPos)
				partData.RelRot = { X = 0, Y = rotYDeg, Z = 0 }
				partData.IsGrounded = AssemblyRegistry.CheckIsGrounded(livePos, size, rotYDeg)
			end
		end
		assembly.Kind = "Structure"
		setDeployedAttributes(assembly, false)
		AssemblyRegistry.BroadcastAssemblyUpdated(assembly.AssemblyId)
	end

	local recalledName = unit.Name
	ActiveUnits[rawUnitId] = nil
	broadcastUnitsToOwner(player.UserId)

	return {
		Success = true,
		Message = "Recalled unit: " .. recalledName,
		UnitId = rawUnitId,
	}
end

-- 3. CommandUnitMove(unitId: string, targetPos: Vec3Data)
commandUnitMoveRemote.OnServerInvoke = function(
	player: Player,
	rawUnitId: unknown,
	rawTargetPos: unknown
): Types.UnitActionResult
	local now = os.clock()
	local lastCmd = lastMoveCmdTimes[player.UserId] or 0
	if now - lastCmd < MOVE_CMD_DEBOUNCE_SECONDS then
		return { Success = false, Message = "Please wait a moment before issuing another move order" }
	end
	lastMoveCmdTimes[player.UserId] = now

	if typeof(rawUnitId) ~= "string" or #rawUnitId == 0 then
		return { Success = false, Message = "Invalid unit ID" }
	end

	local targetVec = parseVec3Data(rawTargetPos)
	if targetVec == nil then
		return { Success = false, Message = "Invalid target position" }
	end

	local unit: LiveUnitState? = ActiveUnits[rawUnitId]
	if unit == nil then
		return { Success = false, Message = "Unit not found" }
	end

	if unit.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You do not own this unit" }
	end

	local assembly = AssemblyRegistry.GetAssembly(unit.AssemblyId)
	if assembly == nil then
		ActiveUnits[rawUnitId] = nil
		broadcastUnitsToOwner(player.UserId)
		return { Success = false, Message = "Unit assembly no longer exists" }
	end

	local stats = UnitStatsCalculator.ComputeStats(assembly, unit.Cargo)
	if not stats.IsMobile then
		return { Success = false, Message = stats.StatusNote }
	end

	-- Clamp target within 220 studs and map bounds
	local deltaXZ = Vector3.new(targetVec.X - unit.AnchorPos.X, 0, targetVec.Z - unit.AnchorPos.Z)
	local clampedPos = targetVec
	if deltaXZ.Magnitude > MAX_WAYPOINT_DISTANCE then
		local dir = deltaXZ.Unit
		clampedPos = Vector3.new(
			unit.AnchorPos.X + dir.X * MAX_WAYPOINT_DISTANCE,
			targetVec.Y,
			unit.AnchorPos.Z + dir.Z * MAX_WAYPOINT_DISTANCE
		)
	end
	clampedPos = Vector3.new(
		math.clamp(clampedPos.X, -MAP_BOUND_LIMIT, MAP_BOUND_LIMIT),
		clampedPos.Y,
		math.clamp(clampedPos.Z, -MAP_BOUND_LIMIT, MAP_BOUND_LIMIT)
	)

	unit.TargetPos = clampedPos
	broadcastUnitsToOwner(player.UserId)

	return {
		Success = true,
		Message = "Unit moving to waypoint",
		UnitId = unit.UnitId,
		Snapshot = buildUnitSnapshot(unit),
	}
end

-- 4. TransferUnitCargo(payload: { UnitId: string, Direction: "Deposit" | "Withdraw", MaterialId: MaterialId, Amount: number })
transferUnitCargoRemote.OnServerInvoke = function(player: Player, rawPayload: unknown): Types.UnitActionResult
	if typeof(rawPayload) ~= "table" then
		return { Success = false, Message = "Invalid cargo transfer payload" }
	end
	local payload = rawPayload :: { [unknown]: unknown }

	local rawUnitId = payload["UnitId"]
	if typeof(rawUnitId) ~= "string" or #rawUnitId == 0 then
		return { Success = false, Message = "Invalid unit ID" }
	end

	local rawDir = payload["Direction"]
	if rawDir ~= "Deposit" and rawDir ~= "Withdraw" then
		return { Success = false, Message = "Invalid transfer direction" }
	end

	local parsedMatId: Types.MaterialId? = tryParseMaterialId(payload["MaterialId"])
	if parsedMatId == nil then
		return { Success = false, Message = "Invalid material ID" }
	end
	local matId: Types.MaterialId = parsedMatId

	local rawAmount = payload["Amount"]
	if not isFiniteNumber(rawAmount) then
		return { Success = false, Message = "Invalid transfer amount" }
	end
	local requestedAmount = math.floor(rawAmount :: number)
	if requestedAmount <= 0 then
		return { Success = false, Message = "Transfer amount must be positive" }
	end

	local unit: LiveUnitState? = ActiveUnits[rawUnitId]
	if unit == nil then
		return { Success = false, Message = "Unit not found" }
	end

	if unit.OwnerUserId ~= player.UserId then
		return { Success = false, Message = "You do not own this unit" }
	end

	local rootPos = getCharacterRootPosition(player)
	if rootPos == nil or (rootPos - unit.AnchorPos).Magnitude > MAX_CARGO_INTERACT_DISTANCE then
		return { Success = false, Message = "Move closer to the unit to transfer cargo (max 28 studs)" }
	end

	local assembly = AssemblyRegistry.GetAssembly(unit.AssemblyId)
	if assembly == nil then
		return { Success = false, Message = "Unit assembly not found" }
	end

	local stats = UnitStatsCalculator.ComputeStats(assembly, unit.Cargo)
	if stats.CargoCapacity <= 0 then
		return { Success = false, Message = "Unit has no Cargo Crate" }
	end

	local matDef = MaterialCatalog.Get(matId)

	if rawDir == "Deposit" then
		local playerHas = InventoryService.GetMaterialCount(player, matId)
		local remainingWeight = math.max(0, stats.CargoCapacity - stats.CargoWeight)
		local maxByWeight = math.floor(remainingWeight / math.max(matDef.Density, 0.01))
		local transferAmt = math.min(requestedAmount, playerHas, maxByWeight)
		if transferAmt <= 0 then
			return { Success = false, Message = "Unit cargo full or no material to load" }
		end

		local consumeMap: Types.InventoryMap = {}
		consumeMap[matId] = transferAmt
		local consumed = InventoryService.ConsumeMaterials(player, consumeMap)
		if not consumed then
			return { Success = false, Message = "Failed to consume material from backpack" }
		end

		local currentUnitAmt: number? = unit.Cargo[matId]
		unit.Cargo[matId] = (if currentUnitAmt ~= nil then currentUnitAmt else 0) + transferAmt
		broadcastUnitsToOwner(player.UserId)

		return {
			Success = true,
			Message = string.format("Loaded %d %s", transferAmt, matDef.DisplayName),
			UnitId = unit.UnitId,
			Snapshot = buildUnitSnapshot(unit),
		}
	else
		local currentUnitAmt: number? = unit.Cargo[matId]
		local unitHas = if currentUnitAmt ~= nil then currentUnitAmt else 0
		local transferAmt = math.min(requestedAmount, unitHas)
		if transferAmt <= 0 then
			return { Success = false, Message = "Unit has none of that material" }
		end

		local actualAdded = InventoryService.AddMaterial(player, matId, transferAmt)
		if actualAdded <= 0 then
			return { Success = false, Message = "Backpack full — cannot unload more" }
		end

		unit.Cargo[matId] = math.max(0, unitHas - actualAdded)
		broadcastUnitsToOwner(player.UserId)

		return {
			Success = true,
			Message = string.format("Unloaded %d %s", actualAdded, matDef.DisplayName),
			UnitId = unit.UnitId,
			Snapshot = buildUnitSnapshot(unit),
		}
	end
end

-- 5. ListUnits()
listUnitsRemote.OnServerInvoke = function(player: Player): { Types.UnitSnapshot }
	return getPlayerUnitSnapshots(player.UserId)
end

-- Kinematic Heartbeat Loop (rigid Anchored CFrame motion)
RunService.Heartbeat:Connect(function(dt: number)
	local clampedDt = math.min(dt, 0.1)
	local staleUnitIds: { string } = {}

	for unitId, unit in pairs(ActiveUnits) do
		local targetPos = unit.TargetPos
		if targetPos == nil then
			continue
		end

		local assembly = AssemblyRegistry.GetAssembly(unit.AssemblyId)
		if assembly == nil then
			table.insert(staleUnitIds, unitId)
			continue
		end

		local stats = UnitStatsCalculator.ComputeStats(assembly, unit.Cargo)
		if not stats.IsMobile then
			unit.TargetPos = nil
			broadcastUnitsToOwner(unit.OwnerUserId)
			continue
		end

		local dx = targetPos.X - unit.AnchorPos.X
		local dz = targetPos.Z - unit.AnchorPos.Z
		local dist = math.sqrt(dx * dx + dz * dz)

		if dist <= ARRIVAL_THRESHOLD then
			unit.TargetPos = nil
			broadcastUnitsToOwner(unit.OwnerUserId)
			continue
		end

		local moveDir = Vector3.new(dx / dist, 0, dz / dist)

		-- Smooth yaw rotation toward movement direction
		local desiredYaw = math.deg(math.atan2(-dx, -dz))
		local yawDelta = shortestAngleDelta(unit.Yaw, desiredYaw)
		local maxTurn = stats.TurnRateDegPerSec * clampedDt
		if math.abs(yawDelta) <= maxTurn then
			unit.Yaw = desiredYaw
		elseif yawDelta > 0 then
			unit.Yaw += maxTurn
		else
			unit.Yaw -= maxTurn
		end

		-- Obstacle raycast ahead of unit
		local obsParams = RaycastParams.new()
		obsParams.FilterType = Enum.RaycastFilterType.Include
		obsParams.FilterDescendantsInstances = getObstacleTargets(unit.AssemblyId)
		obsParams.IgnoreWater = true

		local obsOrigin = unit.AnchorPos + Vector3.new(0, 2.5, 0)
		local obsHit = Workspace:Raycast(obsOrigin, moveDir * (unit.BoundingRadius + 1.5), obsParams)
		if obsHit ~= nil then
			unit.TargetPos = nil
			local owner: Player? = Players:GetPlayerByUserId(unit.OwnerUserId)
			if owner ~= nil then
				toastNotificationRemote:FireClient(owner, "Unit stopped: obstacle ahead")
			end
			broadcastUnitsToOwner(unit.OwnerUserId)
			continue
		end

		-- Advance position horizontally
		local stepDist = math.min(stats.MaxMoveSpeed * clampedDt, dist)
		local nextPos = Vector3.new(
			unit.AnchorPos.X + moveDir.X * stepDist,
			unit.AnchorPos.Y,
			unit.AnchorPos.Z + moveDir.Z * stepDist
		)

		-- Ground-following raycast
		local groundParams = RaycastParams.new()
		groundParams.FilterType = Enum.RaycastFilterType.Include
		groundParams.FilterDescendantsInstances = getGroundTargets()
		groundParams.IgnoreWater = true

		local groundOrigin = Vector3.new(nextPos.X, unit.AnchorPos.Y + 8, nextPos.Z)
		local groundHit = Workspace:Raycast(groundOrigin, Vector3.new(0, -24, 0), groundParams)
		if groundHit ~= nil then
			nextPos = Vector3.new(nextPos.X, groundHit.Position.Y, nextPos.Z)
		end

		-- Rigid multi-part CFrame update (all parts stay Anchored = true)
		local pivotCF = CFrame.new(nextPos) * CFrame.Angles(0, math.rad(unit.Yaw), 0)
		for partId, offset in pairs(unit.LocalOffsets) do
			local entry = AssemblyRegistry.GetPartEntry(partId)
			if entry ~= nil then
				entry.Instance.Anchored = true
				entry.Instance.CFrame = pivotCF
					* CFrame.new(offset.RelPos)
					* CFrame.Angles(0, math.rad(offset.BaseYaw), 0)
			end
		end

		unit.AnchorPos = nextPos
		assembly.Origin = BuildCatalog.Vec3ToData(nextPos)
	end

	for i = 1, #staleUnitIds do
		ActiveUnits[staleUnitIds[i]] = nil
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastMoveCmdTimes[player.UserId] = nil
	local toRemove: { string } = {}
	for unitId, unit in pairs(ActiveUnits) do
		if unit.OwnerUserId == player.UserId then
			table.insert(toRemove, unitId)
		end
	end
	for i = 1, #toRemove do
		ActiveUnits[toRemove[i]] = nil
	end
end)

print("[War-Ever] UnitService 0.5 active")