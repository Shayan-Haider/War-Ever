--!strict
-- src/ServerScriptService/AssemblyRegistry.luau
-- Shared server-authoritative registry for player assemblies, part instances,
-- 15-degree OBB overlap/grounding checks, merging, and structural collapse (Prototype 0.4).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)
local BuildCatalog = require(ReplicatedStorage.Shared.BuildCatalog)
local StructuralValidator = require(ReplicatedStorage.Shared.StructuralValidator)

export type PartIndexEntry = {
	AssemblyId: string,
	Instance: BasePart,
}

local OVERLAP_INSET = 0.25
local COLLAPSE_FADE_DURATION = 0.6
local COLLAPSE_TINT_COLOR = Color3.fromRGB(165, 55, 50)

local function waitForFolder(parent: Instance, folderName: string): Folder
	local inst: Instance? = parent:WaitForChild(folderName, 15)
	if inst == nil or not inst:IsA("Folder") then
		error(`[War-Ever][AssemblyRegistry] Missing Folder '{folderName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteEvent(parent: Instance, remoteName: string): RemoteEvent
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteEvent") then
		error(`[War-Ever][AssemblyRegistry] Missing RemoteEvent '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local remotesFolder = waitForFolder(ReplicatedStorage, "Remotes")
local assembliesFolder = waitForFolder(Workspace, "Assemblies")
local kingdomWorldFolder = waitForFolder(Workspace, "KingdomWorld")
local AssemblyUpdatedRemote = waitForRemoteEvent(remotesFolder, "AssemblyUpdated")

local Assemblies: { [string]: Types.AssemblyData } = {}
local AssemblyModels: { [string]: Model } = {}
local PartIndex: { [string]: PartIndexEntry } = {}

local nextAssemblyCounter = 0
local nextPartCounter = 0
local rng = Random.new()

local function countAssemblyParts(assembly: Types.AssemblyData): number
	local count = 0
	for _ in pairs(assembly.Parts) do
		count += 1
	end
	return count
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

local AssemblyRegistry = {}

function AssemblyRegistry.GetAssembly(assemblyId: string): Types.AssemblyData?
	return Assemblies[assemblyId]
end

function AssemblyRegistry.GetPartEntry(partId: string): PartIndexEntry?
	return PartIndex[partId]
end

function AssemblyRegistry.NextAssemblyId(): string
	nextAssemblyCounter += 1
	return `ASM_{nextAssemblyCounter}`
end

function AssemblyRegistry.NextPartId(): string
	nextPartCounter += 1
	return `P_{nextPartCounter}`
end

function AssemblyRegistry.CheckIsGrounded(worldPos: Vector3, size: Vector3, yawDegrees: number): boolean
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

	local rotY = BuildCatalog.NormalizeYaw(yawDegrees)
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

function AssemblyRegistry.OverlapsExistingPart(
	worldPos: Vector3,
	size: Vector3,
	yawDegrees: number,
	ignorePartId: string?
): boolean
	local rotY = BuildCatalog.NormalizeYaw(yawDegrees)

	for _, assembly in pairs(Assemblies) do
		local origin = BuildCatalog.DataToVec3(assembly.Origin)
		for partId, partData in pairs(assembly.Parts) do
			if ignorePartId == nil or partId ~= ignorePartId then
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
	end

	return false
end

function AssemblyRegistry.OverlapsAnyCharacter(worldPos: Vector3, size: Vector3, yawDegrees: number): boolean
	local rotY = BuildCatalog.NormalizeYaw(yawDegrees)
	local players = Players:GetPlayers()

	for i = 1, #players do
		local character = players[i].Character
		if character ~= nil then
			local humanoidInst: Instance? = character:FindFirstChildOfClass("Humanoid")
			if humanoidInst ~= nil and humanoidInst:IsA("Humanoid") and humanoidInst.Health > 0 then
				local charCFrame, charSize = character:GetBoundingBox()
				if
					BuildCatalog.OrientedBoxesOverlap(
						worldPos,
						size,
						rotY,
						charCFrame.Position,
						charSize,
						0,
						-OVERLAP_INSET
					)
				then
					return true
				end
			end
		end
	end

	return false
end

function AssemblyRegistry.FindAdjacentAssemblies(
	worldPos: Vector3,
	size: Vector3,
	yawDegrees: number
): { string }
	local rotY = BuildCatalog.NormalizeYaw(yawDegrees)
	local sizeData = BuildCatalog.Vec3ToData(size)
	local touchingIds: { string } = {}

	for assemblyId, assembly in pairs(Assemblies) do
		local originVec = BuildCatalog.DataToVec3(assembly.Origin)
		local probePart: Types.PlacedPartData = {
			PartId = "__PROBE__",
			AssemblyId = assemblyId,
			ComponentId = "Foundation",
			MaterialId = "WoodPlank",
			RelPos = BuildCatalog.Vec3ToData(worldPos - originVec),
			RelRot = { X = 0, Y = rotY, Z = 0 },
			Size = sizeData,
			IsGrounded = false,
			CurrentDurability = 1,
			MaxDurability = 1,
			OwnerUserId = 0,
		}

		for _, existingPart in pairs(assembly.Parts) do
			if StructuralValidator.ArePartsAdjacent(assembly.Origin, existingPart, probePart) then
				table.insert(touchingIds, assemblyId)
				break
			end
		end
	end

	table.sort(touchingIds)
	return touchingIds
end

function AssemblyRegistry.CreateAssembly(
	ownerUserId: number,
	kind: Types.AssemblyKind,
	origin: Vector3,
	name: string?
): Types.AssemblyData
	local assemblyId = AssemblyRegistry.NextAssemblyId()
	local displayName = if name ~= nil and name ~= "" then name else `Structure {assemblyId}`

	local assembly: Types.AssemblyData = {
		AssemblyId = assemblyId,
		Name = displayName,
		Kind = kind,
		OwnerUserId = ownerUserId,
		Origin = BuildCatalog.Vec3ToData(origin),
		Parts = {},
	}

	Assemblies[assemblyId] = assembly
	ensureAssemblyModel(assemblyId)
	return assembly
end

function AssemblyRegistry.BroadcastAssemblyUpdated(assemblyId: string): ()
	local assembly: Types.AssemblyData? = Assemblies[assemblyId]
	local count = if assembly ~= nil then countAssemblyParts(assembly) else 0
	AssemblyUpdatedRemote:FireAllClients(assemblyId, count)
end

function AssemblyRegistry.AddPartToAssembly(
	assembly: Types.AssemblyData,
	partData: Types.PlacedPartData,
	suppressBroadcast: boolean?
): BasePart
	local assemblyId = assembly.AssemblyId
	if Assemblies[assemblyId] == nil then
		Assemblies[assemblyId] = assembly
	end

	partData.AssemblyId = assemblyId
	assembly.Parts[partData.PartId] = partData

	local compId: Types.ComponentId = partData.ComponentId
	local matId: Types.MaterialId = partData.MaterialId
	local compDef: Types.ComponentDef = ComponentCatalog.Get(compId)
	local matDef: Types.MaterialDef = MaterialCatalog.Get(matId)

	local originVec = BuildCatalog.DataToVec3(assembly.Origin)
	local worldPos = originVec + BuildCatalog.DataToVec3(partData.RelPos)
	local rotY = BuildCatalog.NormalizeYaw(partData.RelRot.Y)

	local assemblyModel = ensureAssemblyModel(assemblyId)
	local part = Instance.new("Part")
	part.Name = partData.PartId
	part.Shape = compDef.Shape
	part.Size = BuildCatalog.DataToVec3(partData.Size)
	part.Color = matDef.Color
	part.Material = matDef.RobloxMaterial
	part.Anchored = true
	part.CanCollide = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.CFrame = CFrame.new(worldPos) * CFrame.Angles(0, math.rad(rotY), 0)

	part:SetAttribute("PartId", partData.PartId)
	part:SetAttribute("AssemblyId", assemblyId)
	part:SetAttribute("ComponentId", compId)
	part:SetAttribute("MaterialId", matId)
	part:SetAttribute("OwnerUserId", partData.OwnerUserId)

	part.Parent = assemblyModel

	PartIndex[partData.PartId] = {
		AssemblyId = assemblyId,
		Instance = part,
	}

	if suppressBroadcast ~= true then
		AssemblyRegistry.BroadcastAssemblyUpdated(assemblyId)
	end

	return part
end

function AssemblyRegistry.BuildTemporaryMergedAssembly(
	primaryId: string,
	otherIds: { string }
): Types.AssemblyData?
	local primaryAsm: Types.AssemblyData? = Assemblies[primaryId]
	if primaryAsm == nil then
		return nil
	end

	local primaryOrigin = BuildCatalog.DataToVec3(primaryAsm.Origin)
	local mergedParts: { [string]: Types.PlacedPartData } = {}
	for partId, partData in pairs(primaryAsm.Parts) do
		mergedParts[partId] = partData
	end

	for i = 1, #otherIds do
		local secondaryId = otherIds[i]
		if secondaryId ~= primaryId then
			local secondaryAsm: Types.AssemblyData? = Assemblies[secondaryId]
			if secondaryAsm ~= nil then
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

function AssemblyRegistry.MergeAssemblies(primaryId: string, otherIds: { string }): Types.AssemblyData?
	local primaryAsm: Types.AssemblyData? = Assemblies[primaryId]
	if primaryAsm == nil then
		return nil
	end

	local primaryModel = ensureAssemblyModel(primaryId)
	local primaryOrigin = BuildCatalog.DataToVec3(primaryAsm.Origin)

	for i = 1, #otherIds do
		local secondaryId = otherIds[i]
		if secondaryId ~= primaryId then
			local secondaryAsm: Types.AssemblyData? = Assemblies[secondaryId]
			local secondaryModel: Model? = AssemblyModels[secondaryId]
			if secondaryAsm ~= nil then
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
						indexEntry.Instance.Parent = primaryModel
					end
				end

				Assemblies[secondaryId] = nil
				AssemblyModels[secondaryId] = nil
				if secondaryModel ~= nil then
					secondaryModel:Destroy()
				end
			end
		end
	end

	return primaryAsm
end

function AssemblyRegistry.RemovePartAndValidate(partId: string): (Types.AssemblyData?, number)
	local entry: PartIndexEntry? = PartIndex[partId]
	if entry == nil then
		return nil, 0
	end

	local assemblyId = entry.AssemblyId
	local assembly: Types.AssemblyData? = Assemblies[assemblyId]
	PartIndex[partId] = nil
	entry.Instance:Destroy()

	if assembly == nil then
		return nil, 0
	end

	assembly.Parts[partId] = nil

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

	AssemblyRegistry.BroadcastAssemblyUpdated(assemblyId)
	return assembly, collapsedCount
end

return table.freeze(AssemblyRegistry)