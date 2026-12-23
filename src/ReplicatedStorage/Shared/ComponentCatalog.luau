--!strict
-- src/ReplicatedStorage/Shared/ComponentCatalog.luau
-- Immutable unified physical component catalog for buildings (0.3), blueprints (0.4), and modular units (0.5).
-- Imports only Types (strictly acyclic leaf dependency).

local Types = require(script.Parent.Types)

local ALL_IDS: { Types.ComponentId } = {
	"Foundation",
	"Beam",
	"Wall",
	"Floor",
	"Roof",
	"UnitCore",
	"Wheel",
	"CargoCrate",
}

-- Pre-typed AllowedMaterials lists prevent classic --!strict nested literal widening
-- and strictly exclude non-weldable raw resources (IronOre, Coal).
local FOUNDATION_MATERIALS: { Types.MaterialId } = {
	"StoneBlock",
	"Stone",
	"ClayBrick",
	"WoodLog",
	"IronIngot",
}

local BEAM_MATERIALS: { Types.MaterialId } = {
	"WoodLog",
	"WoodPlank",
	"StoneBlock",
	"IronIngot",
}

local WALL_MATERIALS: { Types.MaterialId } = {
	"WoodPlank",
	"WoodLog",
	"ClayBrick",
	"StoneBlock",
	"Stone",
	"IronIngot",
}

local FLOOR_MATERIALS: { Types.MaterialId } = {
	"WoodPlank",
	"StoneBlock",
	"ClayBrick",
	"IronIngot",
}

local ROOF_MATERIALS: { Types.MaterialId } = {
	"WoodPlank",
	"WoodLog",
	"ClayBrick",
	"StoneBlock",
	"IronIngot",
}

local UNIT_CORE_MATERIALS: { Types.MaterialId } = {
	"IronIngot",
	"WoodLog",
	"WoodPlank",
}

local WHEEL_MATERIALS: { Types.MaterialId } = {
	"WoodLog",
	"WoodPlank",
	"Stone",
	"IronIngot",
}

local CARGO_CRATE_MATERIALS: { Types.MaterialId } = {
	"WoodPlank",
	"WoodLog",
	"IronIngot",
}

local DEFINITIONS: { [Types.ComponentId]: Types.ComponentDef } = {
	Foundation = {
		Id = "Foundation",
		DisplayName = "Foundation",
		DefaultMaterial = "StoneBlock",
		AllowedMaterials = FOUNDATION_MATERIALS,
		Size = Vector3.new(8, 2, 8),
		Shape = Enum.PartType.Block,
		IsLoadBearing = true,
		IsUnitCompatible = false,
		BaseDurabilityMultiplier = 1.5,
		UnitStats = nil,
	},
	Beam = {
		Id = "Beam",
		DisplayName = "Structural Beam",
		DefaultMaterial = "WoodLog",
		AllowedMaterials = BEAM_MATERIALS,
		Size = Vector3.new(2, 8, 2),
		Shape = Enum.PartType.Block,
		IsLoadBearing = true,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 1.15,
		UnitStats = {
			Mass = 18,
			PowerOutput = 0,
			MoveSpeedBonus = 0,
			CargoCapacity = 0,
			StructuralIntegrity = 35,
		},
	},
	Wall = {
		Id = "Wall",
		DisplayName = "Wall Panel",
		DefaultMaterial = "WoodPlank",
		AllowedMaterials = WALL_MATERIALS,
		Size = Vector3.new(8, 8, 1),
		Shape = Enum.PartType.Block,
		IsLoadBearing = true,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 1.2,
		UnitStats = {
			Mass = 28,
			PowerOutput = 0,
			MoveSpeedBonus = -0.5,
			CargoCapacity = 0,
			StructuralIntegrity = 45,
		},
	},
	Floor = {
		Id = "Floor",
		DisplayName = "Floor Deck",
		DefaultMaterial = "WoodPlank",
		AllowedMaterials = FLOOR_MATERIALS,
		Size = Vector3.new(8, 1, 8),
		Shape = Enum.PartType.Block,
		IsLoadBearing = true,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 1.0,
		UnitStats = {
			Mass = 24,
			PowerOutput = 0,
			MoveSpeedBonus = 0,
			CargoCapacity = 0,
			StructuralIntegrity = 30,
		},
	},
	Roof = {
		Id = "Roof",
		DisplayName = "Roof Panel",
		DefaultMaterial = "WoodPlank",
		AllowedMaterials = ROOF_MATERIALS,
		Size = Vector3.new(8, 1, 8),
		Shape = Enum.PartType.Block,
		IsLoadBearing = false,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 0.9,
		UnitStats = {
			Mass = 16,
			PowerOutput = 0,
			MoveSpeedBonus = -0.25,
			CargoCapacity = 0,
			StructuralIntegrity = 20,
		},
	},
	UnitCore = {
		Id = "UnitCore",
		DisplayName = "Unit Core",
		DefaultMaterial = "IronIngot",
		AllowedMaterials = UNIT_CORE_MATERIALS,
		Size = Vector3.new(4, 3, 4),
		Shape = Enum.PartType.Block,
		IsLoadBearing = true,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 1.4,
		UnitStats = {
			Mass = 40,
			PowerOutput = 100,
			MoveSpeedBonus = 0,
			CargoCapacity = 10,
			StructuralIntegrity = 80,
		},
	},
	-- Roblox Cylinder Parts rotate around their local X axis: X = thickness, Y == Z = diameter.
	Wheel = {
		Id = "Wheel",
		DisplayName = "Wheel",
		DefaultMaterial = "WoodLog",
		AllowedMaterials = WHEEL_MATERIALS,
		Size = Vector3.new(1.5, 3, 3),
		Shape = Enum.PartType.Cylinder,
		IsLoadBearing = true,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 1.0,
		UnitStats = {
			Mass = 14,
			PowerOutput = 0,
			MoveSpeedBonus = 4,
			CargoCapacity = 0,
			StructuralIntegrity = 25,
		},
	},
	CargoCrate = {
		Id = "CargoCrate",
		DisplayName = "Cargo Crate",
		DefaultMaterial = "WoodPlank",
		AllowedMaterials = CARGO_CRATE_MATERIALS,
		Size = Vector3.new(4, 4, 4),
		Shape = Enum.PartType.Block,
		IsLoadBearing = false,
		IsUnitCompatible = true,
		BaseDurabilityMultiplier = 0.95,
		UnitStats = {
			Mass = 12,
			PowerOutput = 0,
			MoveSpeedBonus = -0.5,
			CargoCapacity = 60,
			StructuralIntegrity = 20,
		},
	},
}

local BY_STRING: { [string]: Types.ComponentDef? } = {}
local ALLOWED_MATERIALS_LOOKUP: { [string]: { [string]: boolean? }? } = {}
local UNIT_COMPATIBLE_IDS: { Types.ComponentId } = {}

for i = 1, #ALL_IDS do
	local id: Types.ComponentId = ALL_IDS[i]
	local def: Types.ComponentDef? = DEFINITIONS[id]
	if def == nil then
		error(`[ComponentCatalog] Missing definition for ComponentId: {id}`)
	end

	assert(def.Id == id, `[ComponentCatalog] Key/Id mismatch for ComponentId: {id}`)
	assert(def.Size.X > 0 and def.Size.Y > 0 and def.Size.Z > 0, `[ComponentCatalog] Size axes must be positive for ComponentId: {id}`)
	assert(def.BaseDurabilityMultiplier > 0, `[ComponentCatalog] BaseDurabilityMultiplier must be positive for ComponentId: {id}`)
	assert(#def.AllowedMaterials > 0, `[ComponentCatalog] AllowedMaterials cannot be empty for ComponentId: {id}`)

	local allowedSet: { [string]: boolean? } = {}
	local hasDefaultMaterial = false
	for j = 1, #def.AllowedMaterials do
		local matId: Types.MaterialId = def.AllowedMaterials[j]
		assert(allowedSet[matId] == nil, `[ComponentCatalog] Duplicate AllowedMaterial '{matId}' for ComponentId: {id}`)
		allowedSet[matId] = true
		if matId == def.DefaultMaterial then
			hasDefaultMaterial = true
		end
	end
	assert(hasDefaultMaterial, `[ComponentCatalog] DefaultMaterial '{def.DefaultMaterial}' must be in AllowedMaterials for ComponentId: {id}`)

	if def.Shape == Enum.PartType.Cylinder then
		assert(def.Size.Y == def.Size.Z, `[ComponentCatalog] Cylinder component '{id}' must have equal Y and Z diameters`)
	end

	local unitStats = def.UnitStats
	if def.IsUnitCompatible then
		if unitStats == nil then
			error(`[ComponentCatalog] Unit-compatible component missing UnitStats: {id}`)
		end
		assert(unitStats.Mass > 0, `[ComponentCatalog] UnitStats.Mass must be positive for ComponentId: {id}`)
		assert(unitStats.PowerOutput >= 0, `[ComponentCatalog] UnitStats.PowerOutput cannot be negative for ComponentId: {id}`)
		assert(unitStats.MoveSpeedBonus == unitStats.MoveSpeedBonus, `[ComponentCatalog] UnitStats.MoveSpeedBonus cannot be NaN for ComponentId: {id}`)
		assert(unitStats.CargoCapacity >= 0, `[ComponentCatalog] UnitStats.CargoCapacity cannot be negative for ComponentId: {id}`)
		assert(unitStats.StructuralIntegrity > 0, `[ComponentCatalog] UnitStats.StructuralIntegrity must be positive for ComponentId: {id}`)
		table.freeze(unitStats)
		table.insert(UNIT_COMPATIBLE_IDS, id)
	else
		if unitStats ~= nil then
			error(`[ComponentCatalog] Non-unit component must not define UnitStats: {id}`)
		end
	end

	table.freeze(def.AllowedMaterials)
	table.freeze(def)
	table.freeze(allowedSet)

	BY_STRING[id] = def
	ALLOWED_MATERIALS_LOOKUP[id] = allowedSet
end

table.freeze(ALL_IDS)
table.freeze(UNIT_COMPATIBLE_IDS)
table.freeze(DEFINITIONS)
table.freeze(BY_STRING)
table.freeze(ALLOWED_MATERIALS_LOOKUP)

local ComponentCatalog = {}

function ComponentCatalog.Get(componentId: Types.ComponentId): Types.ComponentDef
	local def = BY_STRING[componentId]
	if def == nil then
		error(`[ComponentCatalog] Unknown ComponentId: {tostring(componentId)}`, 2)
	end
	return def
end

function ComponentCatalog.TryGet(componentId: string): Types.ComponentDef?
	return BY_STRING[componentId]
end

function ComponentCatalog.IsValid(componentId: unknown): boolean
	if typeof(componentId) ~= "string" then
		return false
	end
	return BY_STRING[componentId] ~= nil
end

function ComponentCatalog.GetAllIds(): { Types.ComponentId }
	return ALL_IDS
end

function ComponentCatalog.GetUnitCompatibleIds(): { Types.ComponentId }
	return UNIT_COMPATIBLE_IDS
end

function ComponentCatalog.IsMaterialAllowed(componentId: Types.ComponentId, materialId: Types.MaterialId): boolean
	local allowedSet = ALLOWED_MATERIALS_LOOKUP[componentId]
	if allowedSet == nil then
		return false
	end
	return allowedSet[materialId] == true
end

return table.freeze(ComponentCatalog)