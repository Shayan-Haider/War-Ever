--!strict
-- src/ReplicatedStorage/Shared/Types.luau
-- Zero-import leaf type contract module for War-Ever (Prototype 0.1).
-- Compatible with the standard Roblox Studio --!strict solver and luau-lsp.

export type MaterialId =
	"WoodLog"
	| "WoodPlank"
	| "Stone"
	| "StoneBlock"
	| "ClayBrick"
	| "IronOre"
	| "Coal"
	| "IronIngot"

export type MaterialDef = {
	Id: MaterialId,
	DisplayName: string,
	RobloxMaterial: Enum.Material,
	Color: Color3,
	Density: number,
	MaxLoad: number,
	MaxOverhang: number,
	Durability: number,
	WeldCompatible: boolean,
}

export type ComponentId =
	"Foundation"
	| "Beam"
	| "Wall"
	| "Floor"
	| "Roof"
	| "UnitCore"
	| "Wheel"
	| "CargoCrate"

export type UnitModuleStats = {
	Mass: number,
	PowerOutput: number,
	MoveSpeedBonus: number,
	CargoCapacity: number,
	StructuralIntegrity: number,
}

export type ComponentDef = {
	Id: ComponentId,
	DisplayName: string,
	DefaultMaterial: MaterialId,
	AllowedMaterials: { MaterialId },
	Size: Vector3,
	Shape: Enum.PartType,
	IsLoadBearing: boolean,
	IsUnitCompatible: boolean,
	BaseDurabilityMultiplier: number,
	UnitStats: UnitModuleStats?,
}

export type ResourceNodeConfig = {
	NodeId: string,
	NodeType: "Tree" | "Boulder" | "IronVein" | "CoalDeposit",
	DisplayName: string,
	ActionText: string,
	YieldMaterial: MaterialId,
	MaxHealth: number,
	BaseYield: number,
	RespawnSeconds: number,
	InteractDistance: number,
	ScaleMin: number,
	ScaleMax: number,
	FootprintRadius: number,
}

local Types = {}

return table.freeze(Types)