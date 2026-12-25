--!strict
-- src/ReplicatedStorage/Shared/Types.luau
-- Zero-import leaf type contract module for War-Ever (Prototypes 0.1, 0.2, 0.3, 0.4 & 0.5).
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

-- === Prototype 0.3 Unified Assembly & Structural Building Types ===

export type Vec3Data = {
	X: number,
	Y: number,
	Z: number,
}

export type AssemblyKind = "Structure" | "Unit"

export type PlacedPartData = {
	PartId: string,
	AssemblyId: string,
	ComponentId: ComponentId,
	MaterialId: MaterialId,
	RelPos: Vec3Data,
	RelRot: Vec3Data, -- degrees (X, Y, Z)
	Size: Vec3Data,
	IsGrounded: boolean,
	CurrentDurability: number,
	MaxDurability: number,
	OwnerUserId: number,
}

export type AssemblyData = {
	AssemblyId: string,
	Name: string,
	Kind: AssemblyKind,
	OwnerUserId: number,
	Origin: Vec3Data,
	Parts: { [string]: PlacedPartData },
}

export type StructuralCheckResult = {
	Stable: boolean,
	UnsupportedPartIds: { string },
	Reason: string?,
}

export type BuildActionResult = {
	Success: boolean,
	Message: string,
	PartId: string?,
	AssemblyId: string?,
	CollapsedCount: number?,
}

-- === Prototype 0.4 Blueprint Types ===

export type BlueprintPartSpec = {
	ComponentId: ComponentId,
	MaterialId: MaterialId,
	RelPos: Vec3Data, -- offset relative to normalized bottom-center anchor (0, 0, 0)
	RelRot: Vec3Data, -- degrees (X, Y, Z)
	Size: Vec3Data,
}

export type BlueprintData = {
	BlueprintId: string,
	Name: string,
	OwnerUserId: number,
	Kind: AssemblyKind, -- "Structure" in 0.4; ready for "Unit" in 0.5
	Parts: { BlueprintPartSpec },
	TotalCost: { [MaterialId]: number },
	PartCount: number,
	CreatedAt: number,
}

export type BlueprintActionResult = {
	Success: boolean,
	Message: string,
	BlueprintId: string?,
	AssemblyId: string?,
	PlacedCount: number?,
}

-- === Prototype 0.5 Modular Unit & Kinematic Vehicle Types ===

export type DerivedUnitStats = {
	PartCount: number,
	CoreCount: number,
	WheelCount: number,
	CargoCrateCount: number,
	DryMass: number,
	CargoWeight: number,
	TotalMass: number,
	TotalPower: number,
	MaxMoveSpeed: number,
	TurnRateDegPerSec: number,
	CargoCapacity: number,
	MaxIntegrity: number,
	IsMobile: boolean,
	StatusNote: string,
}

export type UnitSnapshot = {
	UnitId: string, -- matches AssemblyId
	AssemblyId: string,
	Name: string,
	OwnerUserId: number,
	Position: Vec3Data,
	Yaw: number,
	IsMoving: boolean,
	TargetPos: Vec3Data?,
	Cargo: InventoryMap,
	Stats: DerivedUnitStats,
}

export type UnitActionResult = {
	Success: boolean,
	Message: string,
	UnitId: string?,
	Snapshot: UnitSnapshot?,
}

local Types = {}

return table.freeze(Types)