--!strict
-- src/ReplicatedStorage/Shared/MaterialCatalog.luau
-- Immutable material definitions and physics helpers for War-Ever (Prototype 0.1).
-- Imports only Types (acyclic leaf dependency).

local Types = require(script.Parent.Types)

local MIN_ROBLOX_DENSITY = 0.01
local MAX_ROBLOX_DENSITY = 100

local ALL_IDS: { Types.MaterialId } = {
	"WoodLog",
	"WoodPlank",
	"Stone",
	"StoneBlock",
	"ClayBrick",
	"IronOre",
	"Coal",
	"IronIngot",
}

local DEFINITIONS: { [Types.MaterialId]: Types.MaterialDef } = {
	WoodLog = {
		Id = "WoodLog",
		DisplayName = "Wood Log",
		RobloxMaterial = Enum.Material.Wood,
		Color = Color3.fromRGB(118, 82, 52),
		Density = 0.65,
		MaxLoad = 320,
		MaxOverhang = 2,
		Durability = 100,
		WeldCompatible = true,
	},
	WoodPlank = {
		Id = "WoodPlank",
		DisplayName = "Wood Plank",
		RobloxMaterial = Enum.Material.WoodPlanks,
		Color = Color3.fromRGB(168, 124, 78),
		Density = 0.55,
		MaxLoad = 260,
		MaxOverhang = 3,
		Durability = 90,
		WeldCompatible = true,
	},
	Stone = {
		Id = "Stone",
		DisplayName = "Raw Stone",
		RobloxMaterial = Enum.Material.Slate,
		Color = Color3.fromRGB(122, 125, 130),
		Density = 2.40,
		MaxLoad = 950,
		MaxOverhang = 1,
		Durability = 220,
		WeldCompatible = true,
	},
	StoneBlock = {
		Id = "StoneBlock",
		DisplayName = "Stone Block",
		RobloxMaterial = Enum.Material.Cobblestone,
		Color = Color3.fromRGB(142, 144, 148),
		Density = 2.50,
		MaxLoad = 1250,
		MaxOverhang = 2,
		Durability = 280,
		WeldCompatible = true,
	},
	ClayBrick = {
		Id = "ClayBrick",
		DisplayName = "Clay Brick",
		RobloxMaterial = Enum.Material.Brick,
		Color = Color3.fromRGB(166, 86, 66),
		Density = 1.90,
		MaxLoad = 850,
		MaxOverhang = 2,
		Durability = 200,
		WeldCompatible = true,
	},
	IronOre = {
		Id = "IronOre",
		DisplayName = "Iron Ore",
		RobloxMaterial = Enum.Material.Rock,
		Color = Color3.fromRGB(92, 86, 84),
		Density = 4.60,
		MaxLoad = 600,
		MaxOverhang = 0,
		Durability = 320,
		WeldCompatible = false,
	},
	Coal = {
		Id = "Coal",
		DisplayName = "Coal",
		RobloxMaterial = Enum.Material.Basalt,
		Color = Color3.fromRGB(36, 38, 42),
		Density = 1.35,
		MaxLoad = 120,
		MaxOverhang = 0,
		Durability = 75,
		WeldCompatible = false,
	},
	IronIngot = {
		Id = "IronIngot",
		DisplayName = "Iron Ingot",
		RobloxMaterial = Enum.Material.Metal,
		Color = Color3.fromRGB(164, 170, 178),
		Density = 7.85,
		MaxLoad = 2600,
		MaxOverhang = 5,
		Durability = 520,
		WeldCompatible = true,
	},
}

local BY_STRING: { [string]: Types.MaterialDef? } = {}
local PHYSICAL_PROPERTIES_BY_STRING: { [string]: PhysicalProperties? } = {}

for i = 1, #ALL_IDS do
	local id: Types.MaterialId = ALL_IDS[i]
	local def = DEFINITIONS[id]
	assert(def ~= nil, `[MaterialCatalog] Missing definition for MaterialId: {id}`)
	assert(def.Id == id, `[MaterialCatalog] Key/Id mismatch for MaterialId: {id}`)
	assert(def.Density > 0, `[MaterialCatalog] Density must be positive for MaterialId: {id}`)
	assert(def.MaxLoad >= 0, `[MaterialCatalog] MaxLoad cannot be negative for MaterialId: {id}`)
	assert(def.MaxOverhang >= 0, `[MaterialCatalog] MaxOverhang cannot be negative for MaterialId: {id}`)
	assert(def.Durability > 0, `[MaterialCatalog] Durability must be positive for MaterialId: {id}`)

	table.freeze(def)
	BY_STRING[id] = def

	local baseProps = PhysicalProperties.new(def.RobloxMaterial)
	local clampedDensity = math.clamp(def.Density, MIN_ROBLOX_DENSITY, MAX_ROBLOX_DENSITY)
	PHYSICAL_PROPERTIES_BY_STRING[id] = PhysicalProperties.new(
		clampedDensity,
		baseProps.Friction,
		baseProps.Elasticity,
		baseProps.FrictionWeight,
		baseProps.ElasticityWeight
	)
end

table.freeze(ALL_IDS)
table.freeze(DEFINITIONS)
table.freeze(BY_STRING)
table.freeze(PHYSICAL_PROPERTIES_BY_STRING)

local MaterialCatalog = {}

function MaterialCatalog.Get(materialId: Types.MaterialId): Types.MaterialDef
	local def = BY_STRING[materialId]
	if def == nil then
		error(`[MaterialCatalog] Unknown MaterialId: {tostring(materialId)}`, 2)
	end
	return def
end

function MaterialCatalog.TryGet(materialId: string): Types.MaterialDef?
	return BY_STRING[materialId]
end

function MaterialCatalog.IsValid(materialId: unknown): boolean
	if typeof(materialId) ~= "string" then
		return false
	end
	return BY_STRING[materialId] ~= nil
end

function MaterialCatalog.GetAllIds(): { Types.MaterialId }
	return ALL_IDS
end

function MaterialCatalog.GetPhysicalProperties(materialId: Types.MaterialId): PhysicalProperties
	local props = PHYSICAL_PROPERTIES_BY_STRING[materialId]
	if props == nil then
		error(`[MaterialCatalog] Missing PhysicalProperties for MaterialId: {tostring(materialId)}`, 2)
	end
	return props
end

return table.freeze(MaterialCatalog)