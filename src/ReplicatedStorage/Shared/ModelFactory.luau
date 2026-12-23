--!strict
-- src/ReplicatedStorage/Shared/ModelFactory.luau
-- Procedural multi-part 3D model and unified physical component builders for War-Ever (Prototype 0.1).
-- Imports only Types, MaterialCatalog, and ComponentCatalog (strictly acyclic).

local Types = require(script.Parent.Types)
local MaterialCatalog = require(script.Parent.MaterialCatalog)
local ComponentCatalog = require(script.Parent.ComponentCatalog)

export type ResourceNodeType = "Tree" | "Boulder" | "IronVein" | "CoalDeposit"

local TREE_CONFIG: Types.ResourceNodeConfig = {
	NodeId = "PineTree",
	NodeType = "Tree",
	DisplayName = "Pine Tree",
	ActionText = "Chop",
	YieldMaterial = "WoodLog",
	MaxHealth = 100,
	BaseYield = 4,
	RespawnSeconds = 90,
	InteractDistance = 10,
	ScaleMin = 0.85,
	ScaleMax = 1.30,
	FootprintRadius = 4.5,
}

local BOULDER_CONFIG: Types.ResourceNodeConfig = {
	NodeId = "StoneBoulder",
	NodeType = "Boulder",
	DisplayName = "Stone Boulder",
	ActionText = "Mine",
	YieldMaterial = "Stone",
	MaxHealth = 140,
	BaseYield = 5,
	RespawnSeconds = 120,
	InteractDistance = 10,
	ScaleMin = 0.80,
	ScaleMax = 1.35,
	FootprintRadius = 5.0,
}

local IRON_VEIN_CONFIG: Types.ResourceNodeConfig = {
	NodeId = "IronVein",
	NodeType = "IronVein",
	DisplayName = "Iron Vein",
	ActionText = "Mine",
	YieldMaterial = "IronOre",
	MaxHealth = 200,
	BaseYield = 4,
	RespawnSeconds = 180,
	InteractDistance = 10,
	ScaleMin = 0.85,
	ScaleMax = 1.25,
	FootprintRadius = 5.5,
}

local COAL_DEPOSIT_CONFIG: Types.ResourceNodeConfig = {
	NodeId = "CoalDeposit",
	NodeType = "CoalDeposit",
	DisplayName = "Coal Deposit",
	ActionText = "Mine",
	YieldMaterial = "Coal",
	MaxHealth = 130,
	BaseYield = 5,
	RespawnSeconds = 150,
	InteractDistance = 10,
	ScaleMin = 0.85,
	ScaleMax = 1.25,
	FootprintRadius = 4.5,
}

table.freeze(TREE_CONFIG)
table.freeze(BOULDER_CONFIG)
table.freeze(IRON_VEIN_CONFIG)
table.freeze(COAL_DEPOSIT_CONFIG)

local RESOURCE_NODE_CONFIGS: { [string]: Types.ResourceNodeConfig? } = {
	Tree = TREE_CONFIG,
	Boulder = BOULDER_CONFIG,
	IronVein = IRON_VEIN_CONFIG,
	CoalDeposit = COAL_DEPOSIT_CONFIG,
}
table.freeze(RESOURCE_NODE_CONFIGS)

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) < math.huge
end

local function assertFiniteVector3(vec: Vector3, label: string): ()
	assert(
		isFiniteNumber(vec.X) and isFiniteNumber(vec.Y) and isFiniteNumber(vec.Z),
		`[ModelFactory] {label} must contain finite coordinates`
	)
end

local function createRng(seed: number?): Random
	if seed ~= nil then
		assert(isFiniteNumber(seed), "[ModelFactory] seed must be a finite number")
		return Random.new(seed)
	end
	return Random.new()
end

local function resolveScale(config: Types.ResourceNodeConfig, scale: number?, rng: Random): number
	if scale ~= nil then
		assert(isFiniteNumber(scale) and scale > 0, "[ModelFactory] scale must be a positive finite number")
		return math.clamp(scale, config.ScaleMin, config.ScaleMax)
	end
	return rng:NextNumber(config.ScaleMin, config.ScaleMax)
end

local function shiftColor(baseColor: Color3, delta: number): Color3
	return Color3.new(
		math.clamp(baseColor.R + delta, 0, 1),
		math.clamp(baseColor.G + delta, 0, 1),
		math.clamp(baseColor.B + delta, 0, 1)
	)
end

local function makePart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	shape: Enum.PartType?,
	parent: Instance,
	physicalProperties: PhysicalProperties?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = if shape ~= nil then shape else Enum.PartType.Block
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = true
	part.CastShadow = true
	if physicalProperties ~= nil then
		part.CustomPhysicalProperties = physicalProperties
	end
	part.Parent = parent
	return part
end

local function makeWedge(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	physicalProperties: PhysicalProperties?
): WedgePart
	local wedge = Instance.new("WedgePart")
	wedge.Name = name
	wedge.Size = size
	wedge.CFrame = cframe
	wedge.Color = color
	wedge.Material = material
	wedge.Anchored = true
	wedge.CanCollide = true
	wedge.CastShadow = true
	if physicalProperties ~= nil then
		wedge.CustomPhysicalProperties = physicalProperties
	end
	wedge.Parent = parent
	return wedge
end

local function attachPrompt(
	hostPart: BasePart,
	localWorldOffset: Vector3,
	actionText: string,
	objectText: string,
	maxDistance: number,
	holdDuration: number
): ProximityPrompt
	local attachment = Instance.new("Attachment")
	attachment.Name = "PromptAttachment"
	-- Convert desired model-space offset into hostPart's local space so rotated cylinders/rocks stay upright.
	attachment.Position = hostPart.CFrame:PointToObjectSpace(localWorldOffset)
	attachment.Parent = hostPart

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "InteractPrompt"
	prompt.ActionText = actionText
	prompt.ObjectText = objectText
	prompt.MaxActivationDistance = maxDistance
	prompt.HoldDuration = holdDuration
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.RequiresLineOfSight = false
	prompt.Style = Enum.ProximityPromptStyle.Default
	prompt.Parent = attachment
	return prompt
end

local function finalizeGroundedModel(model: Model, primaryPart: BasePart, targetCFrame: CFrame): ()
	-- Guarantees model:GetPivot() == CFrame.identity in local space before pivoting to targetCFrame,
	-- keeping Y = 0 flush with the ground surface even if primaryPart is translated or rotated.
	primaryPart.PivotOffset = primaryPart.CFrame:Inverse()
	model.PrimaryPart = primaryPart
	model:PivotTo(targetCFrame)
end

local function applyResourceAttributes(
	model: Model,
	config: Types.ResourceNodeConfig,
	scale: number
): ()
	model:SetAttribute("NodeId", config.NodeId)
	model:SetAttribute("NodeType", config.NodeType)
	model:SetAttribute("DisplayName", config.DisplayName)
	model:SetAttribute("YieldMaterial", config.YieldMaterial)
	model:SetAttribute("MaxHealth", config.MaxHealth)
	model:SetAttribute("Health", config.MaxHealth)
	model:SetAttribute("BaseYield", config.BaseYield)
	model:SetAttribute("RespawnSeconds", config.RespawnSeconds)
	model:SetAttribute("FootprintRadius", config.FootprintRadius * scale)
	model:SetAttribute("Scale", scale)
	model:SetAttribute("IsDepleted", false)
end

local ModelFactory = {}

function ModelFactory.GetResourceNodeConfig(nodeType: ResourceNodeType): Types.ResourceNodeConfig
	local config = RESOURCE_NODE_CONFIGS[nodeType]
	if config == nil then
		error(`[ModelFactory] Unknown ResourceNodeType: {tostring(nodeType)}`, 2)
	end
	return config
end

function ModelFactory.CreateComponentPart(
	componentId: Types.ComponentId,
	materialId: Types.MaterialId?,
	cframe: CFrame?,
	sizeOverride: Vector3?,
	anchored: boolean?
): Part
	local compDef = ComponentCatalog.Get(componentId)
	local resolvedMaterialId: Types.MaterialId = if materialId ~= nil
		then materialId
		else compDef.DefaultMaterial
	local matDef = MaterialCatalog.Get(resolvedMaterialId)

	if not ComponentCatalog.IsMaterialAllowed(componentId, resolvedMaterialId) then
		error(
			`[ModelFactory] Material '{resolvedMaterialId}' is not allowed for Component '{componentId}'`,
			2
		)
	end

	local resolvedSize = compDef.Size
	if sizeOverride ~= nil then
		assertFiniteVector3(sizeOverride, "sizeOverride")
		assert(
			sizeOverride.X > 0 and sizeOverride.Y > 0 and sizeOverride.Z > 0,
			"[ModelFactory] sizeOverride axes must be positive"
		)
		if compDef.Shape == Enum.PartType.Cylinder then
			assert(
				math.abs(sizeOverride.Y - sizeOverride.Z) <= 0.001,
				"[ModelFactory] Cylinder component sizeOverride must have equal Y and Z diameters"
			)
		end
		resolvedSize = sizeOverride
	end

	local part = Instance.new("Part")
	part.Name = `{compDef.Id}_{matDef.Id}`
	part.Shape = compDef.Shape
	part.Size = resolvedSize
	part.Material = matDef.RobloxMaterial
	part.Color = matDef.Color
	part.CustomPhysicalProperties = MaterialCatalog.GetPhysicalProperties(resolvedMaterialId)
	part.Anchored = if anchored == nil then true else anchored
	part.CanCollide = true
	part.CastShadow = true
	part.CFrame = if cframe ~= nil then cframe else CFrame.identity

	local maxDurability = math.round(matDef.Durability * compDef.BaseDurabilityMultiplier)
	part:SetAttribute("ComponentId", compDef.Id)
	part:SetAttribute("MaterialId", matDef.Id)
	part:SetAttribute("MaxLoad", matDef.MaxLoad)
	part:SetAttribute("MaxOverhang", matDef.MaxOverhang)
	part:SetAttribute("MaxDurability", maxDurability)
	part:SetAttribute("Durability", maxDurability)
	part:SetAttribute("WeldCompatible", matDef.WeldCompatible)
	part:SetAttribute("IsLoadBearing", compDef.IsLoadBearing)
	part:SetAttribute("IsUnitCompatible", compDef.IsUnitCompatible)

	return part
end

function ModelFactory.CreatePineTree(position: Vector3, scale: number?, seed: number?): Model
	assertFiniteVector3(position, "position")

	local config = TREE_CONFIG
	local rng = createRng(seed)
	local s = resolveScale(config, scale, rng)
	local yaw = rng:NextNumber(0, math.pi * 2)

	local woodMat = MaterialCatalog.Get("WoodLog")
	local woodPhys = MaterialCatalog.GetPhysicalProperties("WoodLog")

	local model = Instance.new("Model")
	model.Name = config.NodeId

	local trunkHeight = 9.5 * s
	local trunkDiameter = 1.65 * s
	local trunkEmbed = 0.4 * s

	-- Roblox Cylinder Part aligns length along local X; rotate +90 deg around Z to stand vertically along Y.
	local trunk = makePart(
		"Trunk",
		Vector3.new(trunkHeight + trunkEmbed, trunkDiameter, trunkDiameter),
		CFrame.new(0, (trunkHeight - trunkEmbed) * 0.5, 0) * CFrame.Angles(0, 0, math.rad(90)),
		shiftColor(woodMat.Color, rng:NextNumber(-0.04, 0.04)),
		woodMat.RobloxMaterial,
		Enum.PartType.Cylinder,
		model,
		woodPhys
	)

	-- 3 buttress roots anchoring the trunk cleanly into terrain.
	for i = 1, 3 do
		local angle = (i - 1) * ((math.pi * 2) / 3) + rng:NextNumber(-0.2, 0.2)
		local rootOffset = CFrame.Angles(0, angle, 0)
			* CFrame.new(trunkDiameter * 0.55, 0.45 * s, 0)
			* CFrame.Angles(0, 0, math.rad(-26))
		makePart(
			`Root_{i}`,
			Vector3.new(1.5 * s, 0.85 * s, 0.7 * s),
			rootOffset,
			shiftColor(woodMat.Color, -0.05),
			woodMat.RobloxMaterial,
			Enum.PartType.Block,
			model,
			woodPhys
		)
	end

	-- 4 layered pine bough tiers using crossed 45-deg foliage slabs for an 8-point conifer silhouette.
	local baseLeafColor = Color3.fromRGB(36, 78, 44)
	local leafShift = rng:NextNumber(-0.04, 0.04)
	local tierWidths: { number } = { 7.6, 6.1, 4.5, 2.9 }
	local tierHeights: { number } = { 2.6, 2.5, 2.3, 2.0 }
	local tierBaseY: { number } = { 5.4, 7.6, 9.6, 11.4 }

	for i = 1, #tierWidths do
		local w = tierWidths[i] * s
		local h = tierHeights[i] * s
		local y = tierBaseY[i] * s
		local tierColor = shiftColor(baseLeafColor, leafShift + (i - 1) * 0.025)
		local twist = rng:NextNumber(-0.18, 0.18)

		makePart(
			`CanopyA_{i}`,
			Vector3.new(w, h, w),
			CFrame.new(0, y, 0) * CFrame.Angles(0, twist, 0),
			tierColor,
			Enum.Material.Grass,
			Enum.PartType.Block,
			model,
			nil
		)
		makePart(
			`CanopyB_{i}`,
			Vector3.new(w * 0.94, h * 0.92, w * 0.94),
			CFrame.new(0, y + 0.1 * s, 0) * CFrame.Angles(0, twist + math.rad(45), 0),
			shiftColor(tierColor, -0.02),
			Enum.Material.Grass,
			Enum.PartType.Block,
			model,
			nil
		)
	end

	makePart(
		"CrownTip",
		Vector3.new(1.4 * s, 1.9 * s, 1.4 * s),
		CFrame.new(0, 13.0 * s, 0) * CFrame.Angles(0, math.rad(22.5), 0),
		shiftColor(baseLeafColor, leafShift + 0.08),
		Enum.Material.Grass,
		Enum.PartType.Block,
		model,
		nil
	)

	attachPrompt(
		trunk,
		Vector3.new(0, math.clamp(3.6 * s, 2.8, 5.0), 0),
		config.ActionText,
		config.DisplayName,
		config.InteractDistance,
		0.6
	)

	applyResourceAttributes(model, config, s)
	finalizeGroundedModel(model, trunk, CFrame.new(position) * CFrame.Angles(0, yaw, 0))
	return model
end

function ModelFactory.CreateStoneBoulder(position: Vector3, scale: number?, seed: number?): Model
	assertFiniteVector3(position, "position")

	local config = BOULDER_CONFIG
	local rng = createRng(seed)
	local s = resolveScale(config, scale, rng)
	local yaw = rng:NextNumber(0, math.pi * 2)

	local stoneMat = MaterialCatalog.Get("Stone")
	local stonePhys = MaterialCatalog.GetPhysicalProperties("Stone")

	local model = Instance.new("Model")
	model.Name = config.NodeId

	local coreHeight = 4.2 * s
	local core = makePart(
		"CoreRock",
		Vector3.new(5.4 * s, coreHeight, 4.8 * s),
		CFrame.new(0, coreHeight * 0.44, 0) * CFrame.Angles(math.rad(4), math.rad(12), math.rad(-5)),
		shiftColor(stoneMat.Color, rng:NextNumber(-0.04, 0.04)),
		stoneMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		stonePhys
	)

	makeWedge(
		"FacetNorth",
		Vector3.new(4.2 * s, 3.6 * s, 3.4 * s),
		CFrame.new(-1.8 * s, 1.55 * s, 1.6 * s) * CFrame.Angles(0, math.rad(35), math.rad(6)),
		shiftColor(stoneMat.Color, -0.05),
		Enum.Material.Rock,
		model,
		stonePhys
	)

	makeWedge(
		"FacetEast",
		Vector3.new(3.8 * s, 3.1 * s, 3.6 * s),
		CFrame.new(2.2 * s, 1.35 * s, -0.7 * s) * CFrame.Angles(0, math.rad(-75), math.rad(-4)),
		shiftColor(stoneMat.Color, 0.04),
		stoneMat.RobloxMaterial,
		model,
		stonePhys
	)

	makePart(
		"ShoulderStone",
		Vector3.new(3.2 * s, 2.4 * s, 2.9 * s),
		CFrame.new(-2.1 * s, 1.0 * s, -1.7 * s) * CFrame.Angles(math.rad(-8), math.rad(28), math.rad(10)),
		shiftColor(stoneMat.Color, -0.07),
		Enum.Material.Rock,
		Enum.PartType.Block,
		model,
		stonePhys
	)

	makePart(
		"CrownSlab",
		Vector3.new(3.6 * s, 1.8 * s, 3.1 * s),
		CFrame.new(0.4 * s, 3.5 * s, 0.3 * s) * CFrame.Angles(math.rad(10), math.rad(-20), math.rad(-12)),
		shiftColor(stoneMat.Color, 0.06),
		stoneMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		stonePhys
	)

	attachPrompt(
		core,
		Vector3.new(0, 3.2 * s, 0),
		config.ActionText,
		config.DisplayName,
		config.InteractDistance,
		0.75
	)

	applyResourceAttributes(model, config, s)
	finalizeGroundedModel(model, core, CFrame.new(position) * CFrame.Angles(0, yaw, 0))
	return model
end

function ModelFactory.CreateIronVein(position: Vector3, scale: number?, seed: number?): Model
	assertFiniteVector3(position, "position")

	local config = IRON_VEIN_CONFIG
	local rng = createRng(seed)
	local s = resolveScale(config, scale, rng)
	local yaw = rng:NextNumber(0, math.pi * 2)

	local stoneMat = MaterialCatalog.Get("Stone")
	local ironMat = MaterialCatalog.Get("IronOre")
	local ironPhys = MaterialCatalog.GetPhysicalProperties("IronOre")
	local stonePhys = MaterialCatalog.GetPhysicalProperties("Stone")

	local model = Instance.new("Model")
	model.Name = config.NodeId

	local hostColor = shiftColor(stoneMat.Color, -0.10)
	local hostCore = makePart(
		"HostRock",
		Vector3.new(5.8 * s, 4.4 * s, 5.2 * s),
		CFrame.new(0, 1.9 * s, 0) * CFrame.Angles(math.rad(-4), math.rad(8), math.rad(5)),
		hostColor,
		Enum.Material.Rock,
		Enum.PartType.Block,
		model,
		stonePhys
	)

	makeWedge(
		"HostFlankA",
		Vector3.new(4.0 * s, 3.5 * s, 3.8 * s),
		CFrame.new(-2.4 * s, 1.5 * s, 1.1 * s) * CFrame.Angles(0, math.rad(60), math.rad(5)),
		shiftColor(hostColor, -0.04),
		Enum.Material.Rock,
		model,
		stonePhys
	)

	makeWedge(
		"HostFlankB",
		Vector3.new(3.8 * s, 3.0 * s, 3.4 * s),
		CFrame.new(2.3 * s, 1.3 * s, -1.4 * s) * CFrame.Angles(0, math.rad(-115), math.rad(-6)),
		shiftColor(hostColor, 0.03),
		Enum.Material.Slate,
		model,
		stonePhys
	)

	-- Metallic/rust iron ore clusters jutting out of the host rock for high visual readability.
	local oreRustAccent = Color3.fromRGB(152, 92, 62)
	local oreOffsets: { Vector3 } = {
		Vector3.new(-1.9, 2.7, -1.7),
		Vector3.new(2.0, 2.4, 1.6),
		Vector3.new(0.2, 4.0, -0.5),
		Vector3.new(-2.4, 1.4, 0.8),
		Vector3.new(1.2, 3.1, -2.0),
		Vector3.new(-0.5, 2.2, 2.4),
	}

	for i = 1, #oreOffsets do
		local pos = oreOffsets[i] * s
		local isMetallicGlint = (i % 2 == 0)
		local chunkColor = if isMetallicGlint
			then shiftColor(ironMat.Color, 0.14)
			else oreRustAccent
		local chunkMat = if isMetallicGlint then Enum.Material.Metal else ironMat.RobloxMaterial
		local rot = CFrame.Angles(
			rng:NextNumber(-0.55, 0.55),
			rng:NextNumber(0, math.pi),
			rng:NextNumber(-0.55, 0.55)
		)

		makePart(
			`IronOreChunk_{i}`,
			Vector3.new(1.55 * s, 1.35 * s, 1.45 * s),
			CFrame.new(pos) * rot,
			chunkColor,
			chunkMat,
			Enum.PartType.Block,
			model,
			ironPhys
		)
	end

	attachPrompt(
		hostCore,
		Vector3.new(0, 3.4 * s, 0),
		config.ActionText,
		config.DisplayName,
		config.InteractDistance,
		0.9
	)

	applyResourceAttributes(model, config, s)
	finalizeGroundedModel(model, hostCore, CFrame.new(position) * CFrame.Angles(0, yaw, 0))
	return model
end

function ModelFactory.CreateCoalDeposit(position: Vector3, scale: number?, seed: number?): Model
	assertFiniteVector3(position, "position")

	local config = COAL_DEPOSIT_CONFIG
	local rng = createRng(seed)
	local s = resolveScale(config, scale, rng)
	local yaw = rng:NextNumber(0, math.pi * 2)

	local coalMat = MaterialCatalog.Get("Coal")
	local coalPhys = MaterialCatalog.GetPhysicalProperties("Coal")
	local stoneMat = MaterialCatalog.Get("Stone")
	local stonePhys = MaterialCatalog.GetPhysicalProperties("Stone")

	local model = Instance.new("Model")
	model.Name = config.NodeId

	local coalCore = makePart(
		"CoalCore",
		Vector3.new(4.6 * s, 3.0 * s, 4.2 * s),
		CFrame.new(0, 1.3 * s, 0) * CFrame.Angles(math.rad(6), math.rad(-14), math.rad(4)),
		coalMat.Color,
		coalMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		coalPhys
	)

	-- Dark shale apron grounding the coal seam.
	makePart(
		"ShaleBase",
		Vector3.new(6.2 * s, 1.1 * s, 5.6 * s),
		CFrame.new(0, 0.35 * s, 0) * CFrame.Angles(0, math.rad(18), 0),
		shiftColor(stoneMat.Color, -0.22),
		Enum.Material.Slate,
		Enum.PartType.Block,
		model,
		stonePhys
	)

	-- Sharp angular coal shards jutting upward from the core.
	local shardSpecs: { Vector3 } = {
		Vector3.new(-1.5, 1.8, 1.1),
		Vector3.new(1.7, 1.6, 0.9),
		Vector3.new(0.2, 2.7, -0.6),
		Vector3.new(-1.2, 1.4, -1.5),
		Vector3.new(1.3, 1.3, -1.3),
	}

	for i = 1, #shardSpecs do
		local pos = shardSpecs[i] * s
		local rot = CFrame.Angles(
			rng:NextNumber(-0.4, 0.4),
			rng:NextNumber(0, math.pi * 2),
			rng:NextNumber(-0.4, 0.4)
		)
		makeWedge(
			`CoalShard_{i}`,
			Vector3.new(1.6 * s, 2.1 * s, 1.9 * s),
			CFrame.new(pos) * rot,
			shiftColor(coalMat.Color, rng:NextNumber(-0.02, 0.04)),
			coalMat.RobloxMaterial,
			model,
			coalPhys
		)
	end

	attachPrompt(
		coalCore,
		Vector3.new(0, 2.8 * s, 0),
		config.ActionText,
		config.DisplayName,
		config.InteractDistance,
		0.7
	)

	applyResourceAttributes(model, config, s)
	finalizeGroundedModel(model, coalCore, CFrame.new(position) * CFrame.Angles(0, yaw, 0))
	return model
end

function ModelFactory.CreateStarterWorkshop(cframe: CFrame): Model
	assertFiniteVector3(cframe.Position, "cframe.Position")

	local model = Instance.new("Model")
	model.Name = "StarterWorkshop"

	local stoneBlockMat = MaterialCatalog.Get("StoneBlock")
	local stoneBlockPhys = MaterialCatalog.GetPhysicalProperties("StoneBlock")
	local woodLogMat = MaterialCatalog.Get("WoodLog")
	local woodLogPhys = MaterialCatalog.GetPhysicalProperties("WoodLog")
	local woodPlankMat = MaterialCatalog.Get("WoodPlank")
	local woodPlankPhys = MaterialCatalog.GetPhysicalProperties("WoodPlank")
	local ironIngotMat = MaterialCatalog.Get("IronIngot")
	local ironIngotPhys = MaterialCatalog.GetPhysicalProperties("IronIngot")

	-- Local coordinate convention: Y = 0 is ground surface; local -Z is the open front entrance.
	-- 1. 16x16 StoneBlock Foundation deck (4 standard 8x2x8 Foundation components, top surface at Y = 2).
	local mainFoundation = ModelFactory.CreateComponentPart(
		"Foundation",
		"StoneBlock",
		CFrame.new(-4, 1, -4),
		nil,
		true
	)
	mainFoundation.Name = "Foundation_FL"
	mainFoundation.Parent = model

	local foundationPositions: { Vector3 } = {
		Vector3.new(4, 1, -4),
		Vector3.new(-4, 1, 4),
		Vector3.new(4, 1, 4),
	}
	for i = 1, #foundationPositions do
		local slab = ModelFactory.CreateComponentPart(
			"Foundation",
			"StoneBlock",
			CFrame.new(foundationPositions[i]),
			nil,
			true
		)
		slab.Name = `Foundation_{i}`
		slab.Parent = model
	end

	-- Front stone entry step (smooth 1-stud climb up onto the Y = 2 deck).
	makePart(
		"EntryStep",
		Vector3.new(8, 1, 2),
		CFrame.new(0, 0.5, -9),
		stoneBlockMat.Color,
		stoneBlockMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		stoneBlockPhys
	)

	-- 2. Structural Timber Posts (5 standard 2x8x2 WoodLog Beam components, Y = 2..10).
	local postPositions: { Vector3 } = {
		Vector3.new(-7, 6, -7),
		Vector3.new(7, 6, -7),
		Vector3.new(-7, 6, 7),
		Vector3.new(0, 6, 7),
		Vector3.new(7, 6, 7),
	}
	for i = 1, #postPositions do
		local post = ModelFactory.CreateComponentPart(
			"Beam",
			"WoodLog",
			CFrame.new(postPositions[i]),
			nil,
			true
		)
		post.Name = `CornerPost_{i}`
		post.Parent = model
	end

	-- Overhead front and rear tie beams supporting the pitched roof.
	local frontHeader = ModelFactory.CreateComponentPart(
		"Beam",
		"WoodLog",
		CFrame.new(0, 10.2, -7),
		Vector3.new(16, 1.2, 1.2),
		true
	)
	frontHeader.Name = "FrontHeaderBeam"
	frontHeader.Parent = model

	local rearHeader = ModelFactory.CreateComponentPart(
		"Beam",
		"WoodLog",
		CFrame.new(0, 10.2, 7),
		Vector3.new(16, 1.2, 1.2),
		true
	)
	rearHeader.Name = "RearHeaderBeam"
	rearHeader.Parent = model

	-- 3. Timber Walls (open front at -Z; enclosed back & left; half-open right for visibility).
	local backWallLeft = ModelFactory.CreateComponentPart(
		"Wall",
		"WoodPlank",
		CFrame.new(-4, 6, 7.5),
		nil,
		true
	)
	backWallLeft.Name = "BackWall_L"
	backWallLeft.Parent = model

	local backWallRight = ModelFactory.CreateComponentPart(
		"Wall",
		"WoodPlank",
		CFrame.new(4, 6, 7.5),
		nil,
		true
	)
	backWallRight.Name = "BackWall_R"
	backWallRight.Parent = model

	local leftWallFront = ModelFactory.CreateComponentPart(
		"Wall",
		"WoodPlank",
		CFrame.new(-7.5, 6, -4) * CFrame.Angles(0, math.rad(90), 0),
		nil,
		true
	)
	leftWallFront.Name = "LeftWall_F"
	leftWallFront.Parent = model

	local leftWallRear = ModelFactory.CreateComponentPart(
		"Wall",
		"WoodPlank",
		CFrame.new(-7.5, 6, 4) * CFrame.Angles(0, math.rad(90), 0),
		nil,
		true
	)
	leftWallRear.Name = "LeftWall_R"
	leftWallRear.Parent = model

	local rightWallRear = ModelFactory.CreateComponentPart(
		"Wall",
		"WoodPlank",
		CFrame.new(7.5, 6, 4) * CFrame.Angles(0, math.rad(90), 0),
		nil,
		true
	)
	rightWallRear.Name = "RightWall_R"
	rightWallRear.Parent = model

	local rightHalfWall = ModelFactory.CreateComponentPart(
		"Wall",
		"StoneBlock",
		CFrame.new(7.5, 3.5, -4) * CFrame.Angles(0, math.rad(90), 0),
		Vector3.new(8, 3, 1),
		true
	)
	rightHalfWall.Name = "RightHalfWall_F"
	rightHalfWall.Parent = model

	-- 4. Pitched ClayBrick A-Frame Roof with WoodLog ridge cap.
	local leftRoof = ModelFactory.CreateComponentPart(
		"Roof",
		"ClayBrick",
		CFrame.new(-4.6, 11.9, 0) * CFrame.Angles(0, 0, math.rad(22)),
		Vector3.new(10.4, 1, 18),
		true
	)
	leftRoof.Name = "RoofSlope_L"
	leftRoof.Parent = model

	local rightRoof = ModelFactory.CreateComponentPart(
		"Roof",
		"ClayBrick",
		CFrame.new(4.6, 11.9, 0) * CFrame.Angles(0, 0, math.rad(-22)),
		Vector3.new(10.4, 1, 18),
		true
	)
	rightRoof.Name = "RoofSlope_R"
	rightRoof.Parent = model

	local ridgeBeam = ModelFactory.CreateComponentPart(
		"Beam",
		"WoodLog",
		CFrame.new(0, 13.9, 0),
		Vector3.new(1.4, 1.4, 18.6),
		true
	)
	ridgeBeam.Name = "RoofRidgeBeam"
	ridgeBeam.Parent = model

	-- 5. Interior Workbench (interactive landmark prop for 0.1).
	local workbenchTop = makePart(
		"WorkbenchTop",
		Vector3.new(6.0, 0.5, 2.8),
		CFrame.new(-3.0, 5.0, 4.5),
		shiftColor(woodPlankMat.Color, 0.05),
		woodPlankMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		woodPlankPhys
	)

	local benchLegOffsets: { Vector3 } = {
		Vector3.new(-5.5, 3.375, 3.4),
		Vector3.new(-0.5, 3.375, 3.4),
		Vector3.new(-5.5, 3.375, 5.6),
		Vector3.new(-0.5, 3.375, 5.6),
	}
	for i = 1, #benchLegOffsets do
		makePart(
			`WorkbenchLeg_{i}`,
			Vector3.new(0.5, 2.75, 0.5),
			CFrame.new(benchLegOffsets[i]),
			woodLogMat.Color,
			woodLogMat.RobloxMaterial,
			Enum.PartType.Block,
			model,
			woodLogPhys
		)
	end

	makePart(
		"WorkbenchShelf",
		Vector3.new(5.4, 0.3, 2.2),
		CFrame.new(-3.0, 3.0, 4.5),
		woodPlankMat.Color,
		woodPlankMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		woodPlankPhys
	)

	makePart(
		"BenchVise",
		Vector3.new(1.2, 0.45, 0.8),
		CFrame.new(-4.8, 5.475, 4.3),
		ironIngotMat.Color,
		ironIngotMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		ironIngotPhys
	)

	attachPrompt(
		workbenchTop,
		Vector3.new(-3.0, 6.2, 4.5),
		"Inspect",
		"Starter Workshop",
		10,
		0.25
	)

	-- 6. Stone Hearth, Glowing Ember Bed, Chimney, and Forging Anvil.
	makePart(
		"ForgeHearth",
		Vector3.new(4.2, 2.4, 3.4),
		CFrame.new(4.2, 3.2, 4.8),
		stoneBlockMat.Color,
		stoneBlockMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		stoneBlockPhys
	)

	makePart(
		"ForgeEmbers",
		Vector3.new(2.6, 0.35, 1.8),
		CFrame.new(4.2, 4.55, 4.6),
		Color3.fromRGB(255, 118, 36),
		Enum.Material.Neon,
		Enum.PartType.Block,
		model,
		nil
	)

	makePart(
		"ForgeChimney",
		Vector3.new(2.6, 10.6, 2.2),
		CFrame.new(4.2, 9.7, 5.6),
		shiftColor(stoneBlockMat.Color, -0.06),
		stoneBlockMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		stoneBlockPhys
	)

	makePart(
		"AnvilStump",
		Vector3.new(1.8, 2.0, 2.0),
		CFrame.new(3.8, 2.9, 0.6) * CFrame.Angles(0, 0, math.rad(90)),
		woodLogMat.Color,
		woodLogMat.RobloxMaterial,
		Enum.PartType.Cylinder,
		model,
		woodLogPhys
	)

	makePart(
		"AnvilBase",
		Vector3.new(1.6, 0.45, 1.1),
		CFrame.new(3.8, 4.025, 0.6),
		shiftColor(ironIngotMat.Color, -0.25),
		ironIngotMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		ironIngotPhys
	)

	makePart(
		"AnvilTop",
		Vector3.new(2.2, 0.55, 0.9),
		CFrame.new(3.8, 4.525, 0.6),
		shiftColor(ironIngotMat.Color, -0.18),
		ironIngotMat.RobloxMaterial,
		Enum.PartType.Block,
		model,
		ironIngotPhys
	)

	-- 7. Starter Supply Cargo Crates (reusing the unified CargoCrate component).
	local interiorCrate = ModelFactory.CreateComponentPart(
		"CargoCrate",
		"WoodPlank",
		CFrame.new(-4.8, 4.0, -3.2) * CFrame.Angles(0, math.rad(14), 0),
		nil,
		true
	)
	interiorCrate.Name = "WorkshopCrate_Interior"
	interiorCrate.Parent = model

	local exteriorCrate = ModelFactory.CreateComponentPart(
		"CargoCrate",
		"WoodPlank",
		CFrame.new(10.2, 1.4, -4.5) * CFrame.Angles(0, math.rad(-18), 0),
		Vector3.new(2.8, 2.8, 2.8),
		true
	)
	exteriorCrate.Name = "WorkshopCrate_Exterior"
	exteriorCrate.Parent = model

	model:SetAttribute("StructureType", "StarterWorkshop")
	model:SetAttribute("IsStarterProp", true)
	model:SetAttribute("IsStaticStructure", true)

	finalizeGroundedModel(model, mainFoundation, cframe)
	return model
end

return table.freeze(ModelFactory)