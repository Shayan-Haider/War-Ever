--!strict
-- src/ReplicatedStorage/Shared/StructuralValidator.luau
-- Pure deterministic structural integrity solver with 15-degree OBB adjacency
-- for War-Ever (Prototype 0.3.1). Zero Workspace mutation.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)

type PartOBB = {
	Center: Vector3,
	Size: Vector3,
	Yaw: number,
	AxisX: Vector2,
	AxisZ: Vector2,
	HalfX: number,
	HalfY: number,
	HalfZ: number,
}

type PartNode = {
	PartId: string,
	Data: Types.PlacedPartData,
	OBB: PartOBB,
	CompDef: Types.ComponentDef,
	MatDef: Types.MaterialDef,
	Weight: number,
}

type SupportPassResult = {
	Supported: { [string]: boolean },
	Depth: { [string]: number },
	ReasonByPart: { [string]: string },
}

local EPSILON = 1e-4
local MIN_CONTACT_AREA = 0.25
local VERTICAL_CENTER_EPS = 0.05
local WEIGHT_VOLUME_SCALE = 8
local MID_AIR_REASON = "Cannot place in mid-air — attach to ground or a support."

local function computePartOBB(origin: Types.Vec3Data, part: Types.PlacedPartData): PartOBB
	local center = Vector3.new(
		origin.X + part.RelPos.X,
		origin.Y + part.RelPos.Y,
		origin.Z + part.RelPos.Z
	)
	local size = BuildCatalog.DataToVec3(part.Size)
	local yaw = BuildCatalog.NormalizeYaw(part.RelRot.Y)
	local rotCF = CFrame.Angles(0, math.rad(yaw), 0)

	return {
		Center = center,
		Size = size,
		Yaw = yaw,
		AxisX = Vector2.new(rotCF.RightVector.X, rotCF.RightVector.Z),
		AxisZ = Vector2.new(rotCF.LookVector.X, rotCF.LookVector.Z),
		HalfX = math.abs(size.X) * 0.5,
		HalfY = math.abs(size.Y) * 0.5,
		HalfZ = math.abs(size.Z) * 0.5,
	}
end

local function projectedOverlapOnAxis(a: PartOBB, b: PartOBB, axis: Vector2, deltaXZ: Vector2): number
	local projDist = math.abs(deltaXZ:Dot(axis))
	local projA = math.abs(a.AxisX:Dot(axis)) * a.HalfX + math.abs(a.AxisZ:Dot(axis)) * a.HalfZ
	local projB = math.abs(b.AxisX:Dot(axis)) * b.HalfX + math.abs(b.AxisZ:Dot(axis)) * b.HalfZ
	return (projA + projB) - projDist
end

local function computeMaxLocalContactArea(a: PartOBB, b: PartOBB): number
	local overlapY = math.max(0, (a.HalfY + b.HalfY) - math.abs(b.Center.Y - a.Center.Y))
	local deltaXZ = Vector2.new(b.Center.X - a.Center.X, b.Center.Z - a.Center.Z)

	local oA1 = math.max(0, projectedOverlapOnAxis(a, b, a.AxisX, deltaXZ))
	local oA2 = math.max(0, projectedOverlapOnAxis(a, b, a.AxisZ, deltaXZ))
	local areaA = math.max(oA1 * oA2, oA1 * overlapY, oA2 * overlapY)

	local oB1 = math.max(0, projectedOverlapOnAxis(a, b, b.AxisX, deltaXZ))
	local oB2 = math.max(0, projectedOverlapOnAxis(a, b, b.AxisZ, deltaXZ))
	local areaB = math.max(oB1 * oB2, oB1 * overlapY, oB2 * overlapY)

	return math.min(areaA, areaB)
end

local function areOBBsAdjacent(a: PartOBB, b: PartOBB): boolean
	if
		not BuildCatalog.OrientedBoxesOverlap(
			a.Center,
			a.Size,
			a.Yaw,
			b.Center,
			b.Size,
			b.Yaw,
			BuildCatalog.AdjacencyTolerance
		)
	then
		return false
	end

	-- Require a real face/edge contact area in both local frames to block corner-only touches.
	return computeMaxLocalContactArea(a, b) >= MIN_CONTACT_AREA
end

local function isDirectVerticalSupport(supportNode: PartNode, upperNode: PartNode): boolean
	if not supportNode.CompDef.IsLoadBearing then
		return false
	end

	local a = supportNode.OBB
	local b = upperNode.OBB
	if b.Center.Y <= a.Center.Y + VERTICAL_CENTER_EPS then
		return false
	end

	local deltaXZ = Vector2.new(b.Center.X - a.Center.X, b.Center.Z - a.Center.Z)
	local oA1 = math.max(0, projectedOverlapOnAxis(a, b, a.AxisX, deltaXZ))
	local oA2 = math.max(0, projectedOverlapOnAxis(a, b, a.AxisZ, deltaXZ))
	local oB1 = math.max(0, projectedOverlapOnAxis(a, b, b.AxisX, deltaXZ))
	local oB2 = math.max(0, projectedOverlapOnAxis(a, b, b.AxisZ, deltaXZ))

	return math.min(oA1 * oA2, oB1 * oB2) >= MIN_CONTACT_AREA
end

local function computePartWeight(obb: PartOBB, matDef: Types.MaterialDef): number
	local volume = math.max(1, math.abs(obb.Size.X * obb.Size.Y * obb.Size.Z))
	return (volume / WEIGHT_VOLUME_SCALE) * matDef.Density
end

local function runSupportPropagation(
	sortedIds: { string },
	nodes: { [string]: PartNode },
	adjacency: { [string]: { string } },
	excludedRoots: { [string]: boolean }
): SupportPassResult
	local bestOverhang: { [string]: number } = {}
	local bestDepth: { [string]: number } = {}
	local visited: { [string]: boolean } = {}
	local reasonByPart: { [string]: string } = {}

	-- Seed all non-excluded Ground Roots with overhang = 0 and depth = 0.
	for i = 1, #sortedIds do
		local partId = sortedIds[i]
		local node = nodes[partId]
		if node.Data.IsGrounded and not excludedRoots[partId] then
			bestOverhang[partId] = 0
			bestDepth[partId] = 0
		end
	end

	-- Deterministic Dijkstra-style shortest-overhang relaxation.
	while true do
		local currentId: string? = nil
		local currentOverhang = math.huge
		local currentDepth = math.huge

		for i = 1, #sortedIds do
			local candidateId = sortedIds[i]
			if not visited[candidateId] then
				local candidateOverhang: number? = bestOverhang[candidateId]
				if candidateOverhang ~= nil then
					local candidateDepth = bestDepth[candidateId] or 0
					if
						candidateOverhang < currentOverhang - EPSILON
						or (
							math.abs(candidateOverhang - currentOverhang) <= EPSILON
							and candidateDepth < currentDepth
						)
					then
						currentId = candidateId
						currentOverhang = candidateOverhang
						currentDepth = candidateDepth
					end
				end
			end
		end

		if currentId == nil then
			break
		end

		visited[currentId] = true
		local uNode = nodes[currentId]

		-- Only propagate support if the source node itself is within its material overhang limit.
		if currentOverhang <= uNode.MatDef.MaxOverhang + EPSILON then
			local neighbors = adjacency[currentId]
			for i = 1, #neighbors do
				local neighborId = neighbors[i]
				if not visited[neighborId] then
					local vNode = nodes[neighborId]
					local nextOverhang: number? = nil

					if isDirectVerticalSupport(uNode, vNode) then
						nextOverhang = 0
					elseif not vNode.MatDef.WeldCompatible then
						if reasonByPart[neighborId] == nil then
							reasonByPart[neighborId] =
								`{vNode.MatDef.DisplayName} cannot cantilever without direct vertical support`
						end
					else
						local dx = vNode.OBB.Center.X - uNode.OBB.Center.X
						local dz = vNode.OBB.Center.Z - uNode.OBB.Center.Z
						local dy = vNode.OBB.Center.Y - uNode.OBB.Center.Y
						local horizDist = math.sqrt(dx * dx + dz * dz)
						local hangPenalty = if dy < -VERTICAL_CENTER_EPS then math.abs(dy) * 0.5 else 0
						local candidateOverhang = currentOverhang + horizDist + hangPenalty

						if candidateOverhang <= vNode.MatDef.MaxOverhang + EPSILON then
							nextOverhang = candidateOverhang
						elseif reasonByPart[neighborId] == nil then
							reasonByPart[neighborId] =
								`Exceeds max overhang ({vNode.MatDef.MaxOverhang} studs) for {vNode.MatDef.DisplayName}`
						end
					end

					if nextOverhang ~= nil then
						local nextDepth = currentDepth + 1
						local prevOverhang: number? = bestOverhang[neighborId]
						local prevDepth: number? = bestDepth[neighborId]

						if
							prevOverhang == nil
							or nextOverhang < prevOverhang - EPSILON
							or (
								math.abs(nextOverhang - prevOverhang) <= EPSILON
								and (prevDepth == nil or nextDepth < prevDepth)
							)
						then
							bestOverhang[neighborId] = nextOverhang
							bestDepth[neighborId] = nextDepth
						end
					end
				end
			end
		end
	end

	local supported: { [string]: boolean } = {}
	for i = 1, #sortedIds do
		local partId = sortedIds[i]
		local oh: number? = bestOverhang[partId]
		if oh ~= nil and oh <= nodes[partId].MatDef.MaxOverhang + EPSILON then
			supported[partId] = true
		end
	end

	return {
		Supported = supported,
		Depth = bestDepth,
		ReasonByPart = reasonByPart,
	}
end

local function findOverloadedGroundRoots(
	sortedIds: { string },
	nodes: { [string]: PartNode },
	adjacency: { [string]: { string } },
	supportPass: SupportPassResult
): { string }
	local supportedIds: { string } = {}
	local accumulatedLoad: { [string]: number } = {}

	for i = 1, #sortedIds do
		local partId = sortedIds[i]
		if supportPass.Supported[partId] then
			table.insert(supportedIds, partId)
			accumulatedLoad[partId] = nodes[partId].Weight
		end
	end

	-- Propagate weight downward from deepest/highest supported parts toward Ground Roots.
	table.sort(supportedIds, function(aId: string, bId: string): boolean
		local depthA = supportPass.Depth[aId] or 0
		local depthB = supportPass.Depth[bId] or 0
		if depthA ~= depthB then
			return depthA > depthB
		end
		local yA = nodes[aId].OBB.Center.Y
		local yB = nodes[bId].OBB.Center.Y
		if math.abs(yA - yB) > EPSILON then
			return yA > yB
		end
		return aId < bId
	end)

	for i = 1, #supportedIds do
		local partId = supportedIds[i]
		local node = nodes[partId]
		local depth = supportPass.Depth[partId] or 0

		if not node.Data.IsGrounded and depth > 0 then
			local verticalParents: { string } = {}
			local allParents: { string } = {}
			local neighbors = adjacency[partId]

			for j = 1, #neighbors do
				local neighborId = neighbors[j]
				if supportPass.Supported[neighborId] then
					local neighborDepth = supportPass.Depth[neighborId] or 0
					if neighborDepth < depth then
						table.insert(allParents, neighborId)
						if isDirectVerticalSupport(nodes[neighborId], node) then
							table.insert(verticalParents, neighborId)
						end
					end
				end
			end

			local targetParents = if #verticalParents > 0 then verticalParents else allParents
			if #targetParents > 0 then
				local share = accumulatedLoad[partId] / #targetParents
				for j = 1, #targetParents do
					local parentId = targetParents[j]
					accumulatedLoad[parentId] = (accumulatedLoad[parentId] or 0) + share
				end
			end
		end
	end

	local overloadedRoots: { string } = {}
	for i = 1, #sortedIds do
		local partId = sortedIds[i]
		local node = nodes[partId]
		if supportPass.Supported[partId] and node.Data.IsGrounded then
			local totalLoad = accumulatedLoad[partId] or node.Weight
			if totalLoad > node.MatDef.MaxLoad + EPSILON then
				table.insert(overloadedRoots, partId)
			end
		end
	end

	return overloadedRoots
end

local StructuralValidator = {}

function StructuralValidator.ArePartsAdjacent(
	origin: Types.Vec3Data,
	partA: Types.PlacedPartData,
	partB: Types.PlacedPartData
): boolean
	local obbA = computePartOBB(origin, partA)
	local obbB = computePartOBB(origin, partB)
	return areOBBsAdjacent(obbA, obbB)
end

function StructuralValidator.ValidateAssembly(assembly: Types.AssemblyData): Types.StructuralCheckResult
	local sortedIds: { string } = {}
	local nodes: { [string]: PartNode } = {}

	for partId, partData in pairs(assembly.Parts) do
		local compId: Types.ComponentId = partData.ComponentId
		local matId: Types.MaterialId = partData.MaterialId
		local compDef: Types.ComponentDef = ComponentCatalog.Get(compId)
		local matDef: Types.MaterialDef = MaterialCatalog.Get(matId)
		local obb = computePartOBB(assembly.Origin, partData)

		table.insert(sortedIds, partId)
		nodes[partId] = {
			PartId = partId,
			Data = partData,
			OBB = obb,
			CompDef = compDef,
			MatDef = matDef,
			Weight = computePartWeight(obb, matDef),
		}
	end

	table.sort(sortedIds)

	if #sortedIds == 0 then
		return {
			Stable = true,
			UnsupportedPartIds = {},
			Reason = nil,
		}
	end

	-- Build deterministic OBB adjacency lists.
	local adjacency: { [string]: { string } } = {}
	for i = 1, #sortedIds do
		adjacency[sortedIds[i]] = {}
	end

	for i = 1, #sortedIds do
		local idA = sortedIds[i]
		local obbA = nodes[idA].OBB
		for j = i + 1, #sortedIds do
			local idB = sortedIds[j]
			if areOBBsAdjacent(obbA, nodes[idB].OBB) then
				table.insert(adjacency[idA], idB)
				table.insert(adjacency[idB], idA)
			end
		end
	end

	-- Identify disconnected mid-air parts BEFORE overhang checks.
	local hasDisconnectedMidAir = false
	for i = 1, #sortedIds do
		local partId = sortedIds[i]
		if not nodes[partId].Data.IsGrounded and #adjacency[partId] == 0 then
			hasDisconnectedMidAir = true
			break
		end
	end

	local excludedRoots: { [string]: boolean } = {}
	local supportPass = runSupportPropagation(sortedIds, nodes, adjacency, excludedRoots)

	-- Verify downward load on Ground Roots; exclude overloaded roots and re-solve if needed.
	local overloadedRoots = findOverloadedGroundRoots(sortedIds, nodes, adjacency, supportPass)
	local overloadReason: string? = nil

	if #overloadedRoots > 0 then
		for i = 1, #overloadedRoots do
			local rootId = overloadedRoots[i]
			excludedRoots[rootId] = true
			if overloadReason == nil then
				overloadReason =
					`Structural overload: {nodes[rootId].MatDef.DisplayName} ground support exceeded MaxLoad`
			end
		end
		supportPass = runSupportPropagation(sortedIds, nodes, adjacency, excludedRoots)
	end

	local unsupportedPartIds: { string } = {}
	local failureReason: string? = if hasDisconnectedMidAir then MID_AIR_REASON else overloadReason

	for i = 1, #sortedIds do
		local partId = sortedIds[i]
		if not supportPass.Supported[partId] then
			table.insert(unsupportedPartIds, partId)
			if failureReason == nil then
				local specificReason: string? = supportPass.ReasonByPart[partId]
				if specificReason ~= nil then
					failureReason = specificReason
				else
					failureReason = "Unsupported structure: no path to a grounded support"
				end
			end
		end
	end

	return {
		Stable = (#unsupportedPartIds == 0),
		UnsupportedPartIds = unsupportedPartIds,
		Reason = failureReason,
	}
end

function StructuralValidator.WouldPartBeSupported(
	assembly: Types.AssemblyData,
	candidatePart: Types.PlacedPartData
): Types.StructuralCheckResult
	-- Check disconnected mid-air state BEFORE overhang checks.
	if not candidatePart.IsGrounded then
		local hasAdjacentNeighbor = false
		for partId, existingPart in pairs(assembly.Parts) do
			if partId ~= candidatePart.PartId then
				if StructuralValidator.ArePartsAdjacent(assembly.Origin, existingPart, candidatePart) then
					hasAdjacentNeighbor = true
					break
				end
			end
		end
		if not hasAdjacentNeighbor then
			return {
				Stable = false,
				UnsupportedPartIds = { candidatePart.PartId },
				Reason = MID_AIR_REASON,
			}
		end
	end

	local tempParts: { [string]: Types.PlacedPartData } = {}
	for partId, partData in pairs(assembly.Parts) do
		tempParts[partId] = partData
	end
	tempParts[candidatePart.PartId] = candidatePart

	local tempAssembly: Types.AssemblyData = {
		AssemblyId = assembly.AssemblyId,
		Name = assembly.Name,
		Kind = assembly.Kind,
		OwnerUserId = assembly.OwnerUserId,
		Origin = assembly.Origin,
		Parts = tempParts,
	}

	return StructuralValidator.ValidateAssembly(tempAssembly)
end

return table.freeze(StructuralValidator)