--!strict
-- src/ServerScriptService/WorldAndModelBuilder.server.luau
-- Deterministic procedural kingdom world & resource node generator for War-Ever (Prototype 0.1).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local ModelFactory = require(ReplicatedStorage.Shared.ModelFactory)

type PlacedNode = {
	X: number,
	Z: number,
	Radius: number,
}

type Bounds2D = {
	MinX: number,
	MaxX: number,
	MinZ: number,
	MaxZ: number,
}

local WORLD_SEED = 20260101
local PLOT_SIZE = 420
local PLOT_HALF = PLOT_SIZE * 0.5
local BASEPLATE_THICKNESS = 16
local EDGE_MARGIN = 14

-- Eastern river strip runs north-south along X = 76 (clear of spawn & workshop).
local RIVER_CENTER_X = 76
local RIVER_HALF_WIDTH = 11
local RIVER_EXCLUSION_MIN_X = RIVER_CENTER_X - RIVER_HALF_WIDTH - 9
local RIVER_EXCLUSION_MAX_X = RIVER_CENTER_X + RIVER_HALF_WIDTH + 9

-- Northern stone ridge spans the northern border (Z <= -146).
local RIDGE_FRONT_Z = -146

-- Spawn & Starter Workshop positions (ground surface is Y = 0).
local SPAWN_POSITION = Vector3.new(0, 0, 0)
local WORKSHOP_POSITION = Vector3.new(0, 0, -36)

local function waitForFolder(parent: Instance, folderName: string): Folder
	local inst: Instance? = parent:WaitForChild(folderName, 15)
	if inst == nil or not inst:IsA("Folder") then
		error(
			`[War-Ever][WorldBuilder] Missing Folder '{folderName}' under {parent:GetFullName()}. Verify Bootstrap.server.luau is inside src/ServerScriptService/`
		)
	end
	return inst
end

local function makePart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	canCollide: boolean?,
	transparency: number?
): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Block
	part.Size = size
	part.CFrame = cframe
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = if canCollide == nil then true else canCollide
	part.Transparency = if transparency == nil then 0 else transparency
	part.CastShadow = (transparency == nil or transparency < 0.25)
	part.Parent = parent
	return part
end

local function makeWedge(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance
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
	wedge.Parent = parent
	return wedge
end

local function configureBaseplate(): Part
	local existing: Instance? = Workspace:FindFirstChild("Baseplate")
	local baseplate: Part

	if existing ~= nil and existing:IsA("Part") then
		baseplate = existing
		-- Clear Roblox's default stud grid Texture/Decal overlays so grass renders cleanly.
		local children = baseplate:GetChildren()
		for i = 1, #children do
			local child = children[i]
			if child:IsA("Texture") or child:IsA("Decal") then
				child:Destroy()
			end
		end
	else
		if existing ~= nil then
			existing:Destroy()
		end
		baseplate = Instance.new("Part")
		baseplate.Name = "Baseplate"
		baseplate.Parent = Workspace
	end

	baseplate.Shape = Enum.PartType.Block
	baseplate.Size = Vector3.new(PLOT_SIZE, BASEPLATE_THICKNESS, PLOT_SIZE)
	-- Center at -thickness/2 so the walkable top surface sits at exact Y = 0.
	baseplate.CFrame = CFrame.new(0, -BASEPLATE_THICKNESS * 0.5, 0)
	baseplate.Material = Enum.Material.Grass
	baseplate.Color = Color3.fromRGB(92, 138, 68)
	baseplate.Anchored = true
	baseplate.CanCollide = true
	baseplate.CastShadow = false
	baseplate.Locked = false
	baseplate:SetAttribute("IsKingdomGround", true)

	return baseplate
end

local function clearDefaultWorkspaceSpawns(): ()
	local children = Workspace:GetChildren()
	for i = 1, #children do
		local child = children[i]
		if child:IsA("SpawnLocation") then
			child:Destroy()
		end
	end
end

local function buildSpawnPadAndCourtyard(kingdomWorld: Folder): SpawnLocation
	local courtyardFolder = Instance.new("Folder")
	courtyardFolder.Name = "SpawnCourtyard"
	courtyardFolder.Parent = kingdomWorld

	-- Cobblestone SpawnLocation (top surface at Y = 0.5).
	local spawnPad = Instance.new("SpawnLocation")
	spawnPad.Name = "KingdomSpawnPad"
	spawnPad.Size = Vector3.new(16, 0.5, 16)
	spawnPad.CFrame = CFrame.new(SPAWN_POSITION.X, 0.25, SPAWN_POSITION.Z)
	spawnPad.Material = Enum.Material.Cobblestone
	spawnPad.Color = Color3.fromRGB(142, 144, 148)
	spawnPad.Anchored = true
	spawnPad.CanCollide = true
	spawnPad.Neutral = true
	spawnPad.Enabled = true
	spawnPad.AllowTeamChangeOnTouch = false
	spawnPad.Duration = 0
	spawnPad.Parent = courtyardFolder

	-- Subtle stone border apron around the spawn pad.
	makePart(
		"SpawnApron",
		Vector3.new(20, 0.2, 20),
		CFrame.new(SPAWN_POSITION.X, 0.1, SPAWN_POSITION.Z),
		Color3.fromRGB(118, 120, 124),
		Enum.Material.Slate,
		courtyardFolder,
		true,
		0
	)

	-- Cobblestone walkway linking SpawnPad (Z = -8) straight to StarterWorkshop entry step (Z = -27).
	makePart(
		"WorkshopWalkway",
		Vector3.new(8, 0.24, 19),
		CFrame.new(0, 0.12, -17.5),
		Color3.fromRGB(134, 136, 138),
		Enum.Material.Cobblestone,
		courtyardFolder,
		true,
		0
	)

	-- Low corner stone bollards framing the spawn courtyard.
	local bollardOffsets: { Vector3 } = {
		Vector3.new(-9.2, 1.0, -9.2),
		Vector3.new(9.2, 1.0, -9.2),
		Vector3.new(-9.2, 1.0, 9.2),
		Vector3.new(9.2, 1.0, 9.2),
	}
	for i = 1, #bollardOffsets do
		makePart(
			`CourtyardBollard_{i}`,
			Vector3.new(1.4, 2.0, 1.4),
			CFrame.new(bollardOffsets[i]),
			Color3.fromRGB(128, 130, 134),
			Enum.Material.Cobblestone,
			courtyardFolder,
			true,
			0
		)
	end

	return spawnPad
end

local function buildRiverStrip(kingdomWorld: Folder): ()
	local riverFolder = Instance.new("Folder")
	riverFolder.Name = "RiverStrip"
	riverFolder.Parent = kingdomWorld

	local riverLength = PLOT_SIZE - 2
	local waterWidth = RIVER_HALF_WIDTH * 2
	local bankWidth = 4.5

	-- Pebble riverbed seated cleanly above Y = 0 to prevent Z-fighting with Baseplate.
	makePart(
		"RiverBed",
		Vector3.new(waterWidth + 2, 0.1, riverLength),
		CFrame.new(RIVER_CENTER_X, 0.05, 0),
		Color3.fromRGB(84, 90, 88),
		Enum.Material.Pebble,
		riverFolder,
		true,
		0
	)

	-- Sandy banks along west and east edges of the river.
	makePart(
		"RiverBank_West",
		Vector3.new(bankWidth, 0.22, riverLength),
		CFrame.new(RIVER_CENTER_X - RIVER_HALF_WIDTH - bankWidth * 0.5, 0.11, 0),
		Color3.fromRGB(184, 166, 128),
		Enum.Material.Sand,
		riverFolder,
		true,
		0
	)

	makePart(
		"RiverBank_East",
		Vector3.new(bankWidth, 0.22, riverLength),
		CFrame.new(RIVER_CENTER_X + RIVER_HALF_WIDTH + bankWidth * 0.5, 0.11, 0),
		Color3.fromRGB(184, 166, 128),
		Enum.Material.Sand,
		riverFolder,
		true,
		0
	)

	-- Translucent wadeable water surface.
	local waterPart = makePart(
		"RiverWater",
		Vector3.new(waterWidth, 0.26, riverLength),
		CFrame.new(RIVER_CENTER_X, 0.23, 0),
		Color3.fromRGB(54, 136, 192),
		Enum.Material.Glass,
		riverFolder,
		false,
		0.32
	)
	waterPart.Reflectance = 0.15

	-- Simple timber footbridge at Z = 0 linking the central kingdom to the eastern pine woods.
	local bridgeDeckY = 1.35
	local bridgeSpan = waterWidth + 6
	local bridgeWidth = 8
	local woodColor = Color3.fromRGB(146, 106, 68)
	local logColor = Color3.fromRGB(110, 76, 48)

	makePart(
		"BridgeDeck",
		Vector3.new(bridgeSpan, 0.5, bridgeWidth),
		CFrame.new(RIVER_CENTER_X, bridgeDeckY, 0),
		woodColor,
		Enum.Material.WoodPlanks,
		riverFolder,
		true,
		0
	)

	-- Entry ramps on west and east banks.
	makeWedge(
		"BridgeRamp_West",
		Vector3.new(bridgeWidth, bridgeDeckY + 0.25, 4.5),
		CFrame.new(RIVER_CENTER_X - bridgeSpan * 0.5 - 2.25, (bridgeDeckY + 0.25) * 0.5, 0)
			* CFrame.Angles(0, math.rad(-90), 0),
		woodColor,
		Enum.Material.WoodPlanks,
		riverFolder
	)

	makeWedge(
		"BridgeRamp_East",
		Vector3.new(bridgeWidth, bridgeDeckY + 0.25, 4.5),
		CFrame.new(RIVER_CENTER_X + bridgeSpan * 0.5 + 2.25, (bridgeDeckY + 0.25) * 0.5, 0)
			* CFrame.Angles(0, math.rad(90), 0),
		woodColor,
		Enum.Material.WoodPlanks,
		riverFolder
	)

	-- Low bridge railings.
	local railZOffsets: { number } = { -bridgeWidth * 0.5 + 0.35, bridgeWidth * 0.5 - 0.35 }
	for i = 1, #railZOffsets do
		local railZ = railZOffsets[i]
		makePart(
			`BridgeRail_{i}`,
			Vector3.new(bridgeSpan, 0.45, 0.45),
			CFrame.new(RIVER_CENTER_X, bridgeDeckY + 1.4, railZ),
			logColor,
			Enum.Material.Wood,
			riverFolder,
			true,
			0
		)
	end
end

local function buildNorthernStoneRidge(kingdomWorld: Folder, rng: Random): ()
	local ridgeFolder = Instance.new("Folder")
	ridgeFolder.Name = "NorthernStoneRidge"
	ridgeFolder.Parent = kingdomWorld

	local baseSlate = Color3.fromRGB(112, 115, 120)
	local darkRock = Color3.fromRGB(92, 95, 102)
	local lightSlate = Color3.fromRGB(130, 132, 136)

	-- Build stepped cliff blocks across the northern border, leaving a natural gorge for the river.
	local cursorX = -PLOT_HALF + 16
	local segmentIndex = 0
	while cursorX <= PLOT_HALF - 16 do
		local inRiverGorge = cursorX > (RIVER_CENTER_X - RIVER_HALF_WIDTH - 10)
			and cursorX < (RIVER_CENTER_X + RIVER_HALF_WIDTH + 10)

		if not inRiverGorge then
			segmentIndex += 1
			local width = rng:NextNumber(22, 34)
			local height = rng:NextNumber(22, 38)
			local depth = rng:NextNumber(26, 38)
			local zPos = -PLOT_HALF + depth * 0.5 + rng:NextNumber(1, 7)
			local yaw = math.rad(rng:NextNumber(-10, 10))
			local colorChoice = if segmentIndex % 3 == 0
				then lightSlate
				elseif segmentIndex % 2 == 0 then baseSlate
				else darkRock

			makePart(
				`RidgeCliff_{segmentIndex}`,
				Vector3.new(width, height, depth),
				CFrame.new(cursorX, height * 0.46, zPos) * CFrame.Angles(0, yaw, 0),
				colorChoice,
				Enum.Material.Slate,
				ridgeFolder,
				true,
				0
			)

			-- Sloped rocky talus wedge facing south into the kingdom foothills.
			local talusHeight = height * rng:NextNumber(0.42, 0.62)
			local talusDepth = rng:NextNumber(14, 22)
			makeWedge(
				`RidgeTalus_{segmentIndex}`,
				Vector3.new(width * 0.92, talusHeight, talusDepth),
				CFrame.new(cursorX + rng:NextNumber(-3, 3), talusHeight * 0.46, zPos + depth * 0.5 + talusDepth * 0.4)
					* CFrame.Angles(0, math.rad(180) + rng:NextNumber(-0.12, 0.12), 0),
				darkRock,
				Enum.Material.Rock,
				ridgeFolder
			)
		end

		cursorX += 24
	end
end

local function isPositionValidForNode(
	x: number,
	z: number,
	radius: number,
	placedNodes: { PlacedNode }
): boolean
	-- Keep inside kingdom margins.
	if math.abs(x) > (PLOT_HALF - EDGE_MARGIN) or math.abs(z) > (PLOT_HALF - EDGE_MARGIN) then
		return false
	end

	-- Keep clear of northern cliff wall.
	if z < (RIDGE_FRONT_Z + radius) then
		return false
	end

	-- Keep clear of the river strip and banks.
	if x > (RIVER_EXCLUSION_MIN_X - radius) and x < (RIVER_EXCLUSION_MAX_X + radius) then
		return false
	end

	-- Keep clear of the spawn pad courtyard.
	local spawnDistSq = (x - SPAWN_POSITION.X) ^ 2 + (z - SPAWN_POSITION.Z) ^ 2
	local spawnClearRadius = 26 + radius
	if spawnDistSq < (spawnClearRadius * spawnClearRadius) then
		return false
	end

	-- Keep clear of the Starter Workshop + front courtyard walkway.
	if x > (-19 - radius) and x < (19 + radius) and z > (-56 - radius) and z < (-8 + radius) then
		return false
	end

	-- Keep clear of bridge approach corridor on both banks (Z around 0).
	if x > (RIVER_EXCLUSION_MIN_X - 14 - radius)
		and x < (RIVER_EXCLUSION_MAX_X + 14 + radius)
		and math.abs(z) < (10 + radius)
	then
		return false
	end

	-- Prevent overlap with any previously placed resource node.
	for i = 1, #placedNodes do
		local other = placedNodes[i]
		local minSep = radius + other.Radius + 2.5
		local dx = x - other.X
		local dz = z - other.Z
		if (dx * dx + dz * dz) < (minSep * minSep) then
			return false
		end
	end

	return true
end

local function scatterNodesInZones(
	nodeType: ModelFactory.ResourceNodeType,
	count: number,
	zones: { Bounds2D },
	resourceNodesFolder: Folder,
	placedNodes: { PlacedNode },
	rng: Random
): number
	local config = ModelFactory.GetResourceNodeConfig(nodeType)
	local clearanceRadius = config.FootprintRadius * config.ScaleMax
	local spawned = 0
	local maxAttempts = count * 28

	for _ = 1, maxAttempts do
		if spawned >= count then
			break
		end

		local zone = zones[rng:NextInteger(1, #zones)]
		local x = rng:NextNumber(zone.MinX, zone.MaxX)
		local z = rng:NextNumber(zone.MinZ, zone.MaxZ)

		if isPositionValidForNode(x, z, clearanceRadius, placedNodes) then
			spawned += 1
			local nodeSeed = rng:NextInteger(1, 2147483640)
			local nodePosition = Vector3.new(x, 0, z)
			local nodeModel: Model

			if nodeType == "Tree" then
				nodeModel = ModelFactory.CreatePineTree(nodePosition, nil, nodeSeed)
			elseif nodeType == "Boulder" then
				nodeModel = ModelFactory.CreateStoneBoulder(nodePosition, nil, nodeSeed)
			elseif nodeType == "IronVein" then
				nodeModel = ModelFactory.CreateIronVein(nodePosition, nil, nodeSeed)
			else
				nodeModel = ModelFactory.CreateCoalDeposit(nodePosition, nil, nodeSeed)
			end

			local instanceId = string.format("%s_%02d", config.NodeId, spawned)
			nodeModel.Name = instanceId
			nodeModel:SetAttribute("NodeInstanceId", instanceId)
			nodeModel.Parent = resourceNodesFolder

			table.insert(placedNodes, {
				X = x,
				Z = z,
				Radius = clearanceRadius,
			})
		end
	end

	return spawned
end

-- === Main World Generation Entry ===
local kingdomWorld = waitForFolder(Workspace, "KingdomWorld")
local resourceNodes = waitForFolder(Workspace, "ResourceNodes")

-- Idempotent regeneration in case generated instances were saved into the place file.
kingdomWorld:ClearAllChildren()
resourceNodes:ClearAllChildren()
clearDefaultWorkspaceSpawns()

local worldRng = Random.new(WORLD_SEED)

configureBaseplate()
buildSpawnPadAndCourtyard(kingdomWorld)
buildRiverStrip(kingdomWorld)
buildNorthernStoneRidge(kingdomWorld, worldRng)

-- Place the Starter Workshop facing directly toward the cobblestone spawn pad.
local workshopCFrame = CFrame.lookAt(WORKSHOP_POSITION, SPAWN_POSITION)
local starterWorkshop = ModelFactory.CreateStarterWorkshop(workshopCFrame)
starterWorkshop.Parent = kingdomWorld

-- Scatter procedural resource nodes across distinct natural biomes with non-overlapping footprints.
local placedNodes: { PlacedNode } = {}

local ironZones: { Bounds2D } = {
	{ MinX = -182, MaxX = 48, MinZ = -138, MaxZ = -102 },
	{ MinX = 104, MaxX = 186, MinZ = -138, MaxZ = -96 },
}

local coalZones: { Bounds2D } = {
	{ MinX = -182, MaxX = -58, MinZ = -136, MaxZ = -78 },
	{ MinX = 104, MaxX = 186, MinZ = -132, MaxZ = -58 },
}

local boulderZones: { Bounds2D } = {
	{ MinX = -184, MaxX = 50, MinZ = -136, MaxZ = -56 },
	{ MinX = -184, MaxX = -76, MinZ = -55, MaxZ = 140 },
	{ MinX = 104, MaxX = 186, MinZ = -126, MaxZ = 40 },
}

local treeZones: { Bounds2D } = {
	{ MinX = -188, MaxX = 48, MinZ = -92, MaxZ = 184 },
	{ MinX = 104, MaxX = 188, MinZ = -92, MaxZ = 184 },
}

-- Place rarer ridge minerals first so dense trees never starve ore placements.
scatterNodesInZones("IronVein", 10, ironZones, resourceNodes, placedNodes, worldRng)
scatterNodesInZones("CoalDeposit", 10, coalZones, resourceNodes, placedNodes, worldRng)
scatterNodesInZones("Boulder", 20, boulderZones, resourceNodes, placedNodes, worldRng)
scatterNodesInZones("Tree", 48, treeZones, resourceNodes, placedNodes, worldRng)

print("[War-Ever] World 0.1 generated")