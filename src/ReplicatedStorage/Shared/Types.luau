--!strict
-- src/ReplicatedStorage/Shared/Types.luau
-- Zero-import leaf type contract module for War-Ever (Prototypes 0.1 & 0.2).
-- Compatible with the standard Roblox Studio --!strict solver and luau-lsp.

-- === Prototype 0.1 Types ===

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

-- === Prototype 0.2 Economy, Tool, Recipe & HUD Types ===

export type InventoryMap = { [MaterialId]: number }

export type ToolId = "BareHands" | "StoneAxe" | "StonePickaxe" | "IronAxe" | "IronPickaxe"

export type NodeType = "Tree" | "Boulder" | "IronVein" | "CoalDeposit"

export type ToolDef = {
	Id: ToolId,
	DisplayName: string,
	EffectiveAgainst: { [NodeType]: number },
	HarvestDamage: number,
	YieldMultiplier: number,
}

export type RecipeId =
	"SawPlanks"
	| "CutStoneBlocks"
	| "FireClayBricks"
	| "SmeltIronIngot"
	| "CraftStoneAxe"
	| "CraftStonePickaxe"
	| "CraftIronAxe"
	| "CraftIronPickaxe"

export type RecipeDef = {
	Id: RecipeId,
	DisplayName: string,
	Category: "Process" | "Tool",
	Inputs: { [MaterialId]: number },
	OutputMaterial: MaterialId?,
	OutputAmount: number?,
	OutputTool: ToolId?,
}

export type PlayerEconomySnapshot = {
	Inventory: InventoryMap,
	EquippedTool: ToolId,
	OwnedTools: { [ToolId]: boolean },
	CarryWeight: number,
	MaxCarryWeight: number,
}

export type ActionResult = {
	Success: boolean,
	Message: string,
}

local Types = {}

return table.freeze(Types)