--!strict
-- src/ReplicatedStorage/Shared/BuildCatalog.luau
-- Static building & modular unit palette, material costs/refunds, placement/structural constants,
-- and 15-degree OBB / SAT geometry helpers for War-Ever (Prototype 0.5).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Types = require(ReplicatedStorage.Shared.Types)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)

local DEMOLISH_REFUND_RATIO = 0.75
local MAX_PLACE_DISTANCE = 40
local MAX_DEMOLISH_DISTANCE = 40
local GROUND_CONTACT_TOLERANCE = 0.65
local ADJACENCY_TOLERANCE = 0.4
local COLLAPSE_CLEANUP_SECONDS = 1.8
local YAW_STEP_DEGREES = 15
local SAT_EPSILON = 1e-5
local MIN_INSET_LIMIT = 0.05

local COMPONENT_ORDER: { Types.ComponentId } = {
	"Foundation",
	"Wall",
	"Floor",
	"Beam",
	"Roof",
	"UnitCore",
	"Wheel",
	"CargoCrate",
}

local GRID_SNAP_PRESETS: { number } = {
	2,
	1,
	0.5,
}

local COMPONENT_COSTS: { [Types.ComponentId]: number? } = {
	Foundation = 4,
	Wall = 3,
	Floor = 3,
	Beam = 2,
	Roof = 3,
	UnitCore = 4,
	Wheel = 2,
	CargoCrate = 3,
}

local BUILDABLE_BY_STRING: { [string]: Types.ComponentId? } = {}

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) ~= math.huge
end

-- Validate palette entries against ComponentCatalog and MaterialCatalog at load time.
for i = 1, #COMPONENT_ORDER do
	local compId: Types.ComponentId = COMPONENT_ORDER[i]
	local cost: number? = COMPONENT_COSTS[compId]
	assert(
		cost ~= nil and cost > 0 and cost % 1 == 0,
		`[BuildCatalog] Missing or invalid integer build cost for ComponentId: {compId}`
	)

	local compDef: Types.ComponentDef = ComponentCatalog.Get(compId)
	assert(compDef.Id == compId, `[BuildCatalog] ComponentCatalog Id mismatch for: {compId}`)
	assert(#compDef.AllowedMaterials > 0, `[BuildCatalog] Component has no AllowedMaterials: {compId}`)

	for j = 1, #compDef.AllowedMaterials do
		local matId: Types.MaterialId = compDef.AllowedMaterials[j]
		local matDef: Types.MaterialDef = MaterialCatalog.Get(matId)
		assert(matDef.Id == matId, `[BuildCatalog] MaterialCatalog Id mismatch for: {matId}`)
	end

	BUILDABLE_BY_STRING[compId] = compId
end

table.freeze(COMPONENT_ORDER)
table.freeze(GRID_SNAP_PRESETS)
table.freeze(COMPONENT_COSTS)
table.freeze(BUILDABLE_BY_STRING)

local BuildCatalog = {
	ComponentOrder = COMPONENT_ORDER,
	DemolishRefundRatio = DEMOLISH_REFUND_RATIO,
	MaxPlaceDistance = MAX_PLACE_DISTANCE,
	MaxDemolishDistance = MAX_DEMOLISH_DISTANCE,
	GroundContactTolerance = GROUND_CONTACT_TOLERANCE,
	AdjacencyTolerance = ADJACENCY_TOLERANCE,
	GridSnapPresets = GRID_SNAP_PRESETS,
	CollapseCleanupSeconds = COLLAPSE_CLEANUP_SECONDS,
}

function BuildCatalog.TryGetBuildableComponent(value: unknown): Types.ComponentId?
	if typeof(value) ~= "string" then
		return nil
	end
	return BUILDABLE_BY_STRING[value]
end

function BuildCatalog.IsBuildableComponent(value: unknown): boolean
	return BuildCatalog.TryGetBuildableComponent(value) ~= nil
end

function BuildCatalog.IsUnitComponent(componentId: Types.ComponentId): boolean
	return componentId == "UnitCore" or componentId == "Wheel" or componentId == "CargoCrate"
end

function BuildCatalog.IsMaterialAllowedForComponent(
	componentId: Types.ComponentId,
	materialId: Types.MaterialId
): boolean
	local compDef: Types.ComponentDef = ComponentCatalog.Get(componentId)
	local allowed: { Types.MaterialId } = compDef.AllowedMaterials
	for i = 1, #allowed do
		if allowed[i] == materialId then
			return true
		end
	end
	return false
end

function BuildCatalog.GetBuildCost(
	componentId: Types.ComponentId,
	materialId: Types.MaterialId
): { [Types.MaterialId]: number }?
	local baseCost: number? = COMPONENT_COSTS[componentId]
	if baseCost == nil then
		return nil
	end
	if not BuildCatalog.IsMaterialAllowedForComponent(componentId, materialId) then
		return nil
	end

	local cost: { [Types.MaterialId]: number } = {}
	cost[materialId] = baseCost
	return cost
end

function BuildCatalog.GetDemolishRefund(
	componentId: Types.ComponentId,
	materialId: Types.MaterialId
): { [Types.MaterialId]: number }?
	local baseCost: number? = COMPONENT_COSTS[componentId]
	if baseCost == nil then
		return nil
	end
	if not BuildCatalog.IsMaterialAllowedForComponent(componentId, materialId) then
		return nil
	end

	local refundAmount = math.max(1, math.floor(baseCost * DEMOLISH_REFUND_RATIO))
	local refund: { [Types.MaterialId]: number } = {}
	refund[materialId] = refundAmount
	return refund
end

function BuildCatalog.SnapPosition(pos: Vector3, gridSize: number): Vector3
	if not isFiniteNumber(gridSize) or gridSize <= 0 then
		return pos
	end

	local x = math.floor(pos.X / gridSize + 0.5) * gridSize
	local y = math.floor(pos.Y / gridSize + 0.5) * gridSize
	local z = math.floor(pos.Z / gridSize + 0.5) * gridSize
	return Vector3.new(x, y, z)
end

function BuildCatalog.NormalizeYaw(degrees: number): number
	if not isFiniteNumber(degrees) then
		return 0
	end

	local snapped = math.floor(degrees / YAW_STEP_DEGREES + 0.5) * YAW_STEP_DEGREES
	local wrapped = snapped % 360
	if wrapped == 0 then
		return 0
	end
	return wrapped
end

function BuildCatalog.GetRotatedExtents(size: Vector3, yawDegrees: number): Vector3
	local yaw = BuildCatalog.NormalizeYaw(yawDegrees)
	local absX = math.abs(size.X)
	local absY = math.abs(size.Y)
	local absZ = math.abs(size.Z)

	if yaw == 0 or yaw == 180 then
		return Vector3.new(absX, absY, absZ)
	elseif yaw == 90 or yaw == 270 then
		return Vector3.new(absZ, absY, absX)
	end

	local rad = math.rad(yaw)
	local c = math.abs(math.cos(rad))
	local s = math.abs(math.sin(rad))
	return Vector3.new(absX * c + absZ * s, absY, absX * s + absZ * c)
end

function BuildCatalog.GetNormalHalfExtent(size: Vector3, yawDegrees: number, normal: Vector3): number
	local unitNormal = if normal.Magnitude > 1e-6 then normal.Unit else Vector3.new(0, 1, 0)
	local yaw = BuildCatalog.NormalizeYaw(yawDegrees)
	local rotCF = CFrame.Angles(0, math.rad(yaw), 0)

	local hx = math.abs(size.X) * 0.5
	local hy = math.abs(size.Y) * 0.5
	local hz = math.abs(size.Z) * 0.5

	return math.abs(rotCF.RightVector:Dot(unitNormal)) * hx
		+ math.abs(rotCF.UpVector:Dot(unitNormal)) * hy
		+ math.abs(rotCF.LookVector:Dot(unitNormal)) * hz
end

function BuildCatalog.OrientedBoxesOverlap(
	posA: Vector3,
	sizeA: Vector3,
	yawA: number,
	posB: Vector3,
	sizeB: Vector3,
	yawB: number,
	margin: number
): boolean
	local safeMargin = if isFiniteNumber(margin) then margin else 0

	-- 1. 1D Y-interval overlap check.
	local hyA = math.abs(sizeA.Y) * 0.5
	local hyB = math.abs(sizeB.Y) * 0.5
	local ySum = hyA + hyB
	local dy = math.abs(posB.Y - posA.Y)
	if safeMargin < 0 then
		local yLimit = math.max(MIN_INSET_LIMIT, ySum + safeMargin)
		if dy >= yLimit then
			return false
		end
	else
		if dy > ySum + safeMargin + SAT_EPSILON then
			return false
		end
	end

	-- 2. 2D SAT on XZ plane using the 4 oriented local axes of box A and box B.
	local rotA = CFrame.Angles(0, math.rad(BuildCatalog.NormalizeYaw(yawA)), 0)
	local rotB = CFrame.Angles(0, math.rad(BuildCatalog.NormalizeYaw(yawB)), 0)

	local ax1 = Vector2.new(rotA.RightVector.X, rotA.RightVector.Z)
	local ax2 = Vector2.new(rotA.LookVector.X, rotA.LookVector.Z)
	local bx1 = Vector2.new(rotB.RightVector.X, rotB.RightVector.Z)
	local bx2 = Vector2.new(rotB.LookVector.X, rotB.LookVector.Z)

	local hxA = math.abs(sizeA.X) * 0.5
	local hzA = math.abs(sizeA.Z) * 0.5
	local hxB = math.abs(sizeB.X) * 0.5
	local hzB = math.abs(sizeB.Z) * 0.5

	local deltaXZ = Vector2.new(posB.X - posA.X, posB.Z - posA.Z)
	local axes: { Vector2 } = { ax1, ax2, bx1, bx2 }

	for i = 1, 4 do
		local axis = axes[i]
		local projDist = math.abs(deltaXZ:Dot(axis))
		local projA = math.abs(ax1:Dot(axis)) * hxA + math.abs(ax2:Dot(axis)) * hzA
		local projB = math.abs(bx1:Dot(axis)) * hxB + math.abs(bx2:Dot(axis)) * hzB
		local sumProj = projA + projB

		if safeMargin < 0 then
			local limit = math.max(MIN_INSET_LIMIT, sumProj + safeMargin)
			if projDist >= limit then
				return false
			end
		else
			if projDist > sumProj + safeMargin + SAT_EPSILON then
				return false
			end
		end
	end

	return true
end

function BuildCatalog.Vec3ToData(v: Vector3): Types.Vec3Data
	return {
		X = v.X,
		Y = v.Y,
		Z = v.Z,
	}
end

function BuildCatalog.DataToVec3(d: Types.Vec3Data): Vector3
	return Vector3.new(d.X, d.Y, d.Z)
end

return table.freeze(BuildCatalog)