--!strict
-- src/ReplicatedStorage/Shared/EconomyCatalog.luau
-- Immutable tool definitions, workshop recipes, starter inventory, and economy lookup helpers for War-Ever (Prototype 0.2).
-- Imports only Types (strictly acyclic leaf dependency).

local Types = require(script.Parent.Types)

local BASE_MAX_CARRY_WEIGHT = 1000

local ALL_MATERIAL_IDS: { Types.MaterialId } = {
	"WoodLog",
	"WoodPlank",
	"Stone",
	"StoneBlock",
	"ClayBrick",
	"IronOre",
	"Coal",
	"IronIngot",
}

local ALL_NODE_TYPES: { Types.NodeType } = {
	"Tree",
	"Boulder",
	"IronVein",
	"CoalDeposit",
}

local TOOL_ORDER: { Types.ToolId } = {
	"BareHands",
	"StoneAxe",
	"StonePickaxe",
	"IronAxe",
	"IronPickaxe",
}

local TOOLS: { [Types.ToolId]: Types.ToolDef } = {
	BareHands = {
		Id = "BareHands",
		DisplayName = "Bare Hands",
		EffectiveAgainst = {
			Tree = 1.0,
			Boulder = 1.0,
			IronVein = 1.0,
			CoalDeposit = 1.0,
		},
		HarvestDamage = 1,
		YieldMultiplier = 1.0,
	},
	StoneAxe = {
		Id = "StoneAxe",
		DisplayName = "Stone Axe",
		EffectiveAgainst = {
			Tree = 2.0,
			Boulder = 1.0,
			IronVein = 1.0,
			CoalDeposit = 1.0,
		},
		HarvestDamage = 2,
		YieldMultiplier = 1.25,
	},
	StonePickaxe = {
		Id = "StonePickaxe",
		DisplayName = "Stone Pickaxe",
		EffectiveAgainst = {
			Tree = 1.0,
			Boulder = 2.0,
			IronVein = 1.25,
			CoalDeposit = 2.0,
		},
		HarvestDamage = 2,
		YieldMultiplier = 1.25,
	},
	IronAxe = {
		Id = "IronAxe",
		DisplayName = "Iron Axe",
		EffectiveAgainst = {
			Tree = 3.0,
			Boulder = 1.0,
			IronVein = 1.0,
			CoalDeposit = 1.0,
		},
		HarvestDamage = 3,
		YieldMultiplier = 1.5,
	},
	IronPickaxe = {
		Id = "IronPickaxe",
		DisplayName = "Iron Pickaxe",
		EffectiveAgainst = {
			Tree = 1.0,
			Boulder = 3.0,
			IronVein = 3.0,
			CoalDeposit = 3.0,
		},
		HarvestDamage = 3,
		YieldMultiplier = 1.5,
	},
}

local RECIPE_ORDER: { Types.RecipeId } = {
	"SawPlanks",
	"CutStoneBlocks",
	"FireClayBricks",
	"SmeltIronIngot",
	"CraftStoneAxe",
	"CraftStonePickaxe",
	"CraftIronAxe",
	"CraftIronPickaxe",
}

local RECIPES: { [Types.RecipeId]: Types.RecipeDef } = {
	SawPlanks = {
		Id = "SawPlanks",
		DisplayName = "Saw Planks",
		Category = "Process",
		Inputs = {
			WoodLog = 2,
		},
		OutputMaterial = "WoodPlank",
		OutputAmount = 4,
		OutputTool = nil,
	},
	CutStoneBlocks = {
		Id = "CutStoneBlocks",
		DisplayName = "Cut Stone Blocks",
		Category = "Process",
		Inputs = {
			Stone = 2,
		},
		OutputMaterial = "StoneBlock",
		OutputAmount = 3,
		OutputTool = nil,
	},
	FireClayBricks = {
		Id = "FireClayBricks",
		DisplayName = "Fire Clay Bricks",
		Category = "Process",
		Inputs = {
			Stone = 2,
			Coal = 1,
		},
		OutputMaterial = "ClayBrick",
		OutputAmount = 3,
		OutputTool = nil,
	},
	SmeltIronIngot = {
		Id = "SmeltIronIngot",
		DisplayName = "Smelt Iron Ingot",
		Category = "Process",
		Inputs = {
			IronOre = 2,
			Coal = 1,
		},
		OutputMaterial = "IronIngot",
		OutputAmount = 2,
		OutputTool = nil,
	},
	CraftStoneAxe = {
		Id = "CraftStoneAxe",
		DisplayName = "Craft Stone Axe",
		Category = "Tool",
		Inputs = {
			WoodLog = 3,
			Stone = 3,
		},
		OutputMaterial = nil,
		OutputAmount = nil,
		OutputTool = "StoneAxe",
	},
	CraftStonePickaxe = {
		Id = "CraftStonePickaxe",
		DisplayName = "Craft Stone Pickaxe",
		Category = "Tool",
		Inputs = {
			WoodLog = 3,
			Stone = 4,
		},
		OutputMaterial = nil,
		OutputAmount = nil,
		OutputTool = "StonePickaxe",
	},
	CraftIronAxe = {
		Id = "CraftIronAxe",
		DisplayName = "Craft Iron Axe",
		Category = "Tool",
		Inputs = {
			WoodPlank = 4,
			IronIngot = 3,
		},
		OutputMaterial = nil,
		OutputAmount = nil,
		OutputTool = "IronAxe",
	},
	CraftIronPickaxe = {
		Id = "CraftIronPickaxe",
		DisplayName = "Craft Iron Pickaxe",
		Category = "Tool",
		Inputs = {
			WoodPlank = 4,
			IronIngot = 4,
		},
		OutputMaterial = nil,
		OutputAmount = nil,
		OutputTool = "IronPickaxe",
	},
}

-- Prototype playtest starter pack
local STARTER_INVENTORY: Types.InventoryMap = {
	WoodLog = 30,
	WoodPlank = 30,
	Stone = 30,
	StoneBlock = 25,
	ClayBrick = 20,
	IronOre = 15,
	Coal = 15,
	IronIngot = 20,
}

local TOOL_BY_STRING: { [string]: Types.ToolDef? } = {}
local RECIPE_BY_STRING: { [string]: Types.RecipeDef? } = {}

assert(BASE_MAX_CARRY_WEIGHT > 0, "[EconomyCatalog] BaseMaxCarryWeight must be positive")

-- Validate and deep-freeze all Tools.
for i = 1, #TOOL_ORDER do
	local id: Types.ToolId = TOOL_ORDER[i]
	local def: Types.ToolDef? = TOOLS[id]
	if def == nil then
		error(`[EconomyCatalog] Missing definition for ToolId: {id}`)
	end

	assert(def.Id == id, `[EconomyCatalog] Key/Id mismatch for ToolId: {id}`)
	assert(def.HarvestDamage > 0, `[EconomyCatalog] HarvestDamage must be positive for ToolId: {id}`)
	assert(def.YieldMultiplier > 0, `[EconomyCatalog] YieldMultiplier must be positive for ToolId: {id}`)

	for j = 1, #ALL_NODE_TYPES do
		local nodeType: Types.NodeType = ALL_NODE_TYPES[j]
		local mult: number? = def.EffectiveAgainst[nodeType]
		if mult == nil or mult <= 0 then
			error(`[EconomyCatalog] Missing or invalid EffectiveAgainst[{nodeType}] for ToolId: {id}`)
		end
	end

	table.freeze(def.EffectiveAgainst)
	table.freeze(def)
	TOOL_BY_STRING[id] = def
end

-- Validate and deep-freeze all Recipes.
for i = 1, #RECIPE_ORDER do
	local id: Types.RecipeId = RECIPE_ORDER[i]
	local def: Types.RecipeDef? = RECIPES[id]
	if def == nil then
		error(`[EconomyCatalog] Missing definition for RecipeId: {id}`)
	end

	assert(def.Id == id, `[EconomyCatalog] Key/Id mismatch for RecipeId: {id}`)

	local inputCount = 0
	for j = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[j]
		local qty: number? = def.Inputs[matId]
		if qty ~= nil then
			assert(qty > 0 and qty % 1 == 0, `[EconomyCatalog] Input '{matId}' must be a positive integer for RecipeId: {id}`)
			inputCount += 1
		end
	end
	assert(inputCount > 0, `[EconomyCatalog] Recipe must require at least one input: {id}`)

	local outputMaterial = def.OutputMaterial
	local outputAmount = def.OutputAmount
	local outputTool = def.OutputTool

	if def.Category == "Process" then
		assert(outputMaterial ~= nil, `[EconomyCatalog] Process recipe missing OutputMaterial: {id}`)
		assert(
			outputAmount ~= nil and outputAmount > 0 and outputAmount % 1 == 0,
			`[EconomyCatalog] Process recipe requires positive integer OutputAmount: {id}`
		)
		assert(outputTool == nil, `[EconomyCatalog] Process recipe must not define OutputTool: {id}`)
	else
		if outputTool == nil then
			error(`[EconomyCatalog] Tool recipe missing OutputTool: {id}`)
		end
		assert(TOOL_BY_STRING[outputTool] ~= nil, `[EconomyCatalog] Tool recipe references unknown ToolId '{outputTool}': {id}`)
		assert(outputMaterial == nil and outputAmount == nil, `[EconomyCatalog] Tool recipe must not define material output: {id}`)
	end

	table.freeze(def.Inputs)
	table.freeze(def)
	RECIPE_BY_STRING[id] = def
end

-- Validate and freeze StarterInventory across every MaterialId.
for i = 1, #ALL_MATERIAL_IDS do
	local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
	local qty: number? = STARTER_INVENTORY[matId]
	if qty == nil or qty < 0 or qty % 1 ~= 0 then
		error(`[EconomyCatalog] StarterInventory missing or invalid quantity for MaterialId: {matId}`)
	end
end

table.freeze(ALL_MATERIAL_IDS)
table.freeze(ALL_NODE_TYPES)
table.freeze(TOOL_ORDER)
table.freeze(TOOLS)
table.freeze(RECIPE_ORDER)
table.freeze(RECIPES)
table.freeze(STARTER_INVENTORY)
table.freeze(TOOL_BY_STRING)
table.freeze(RECIPE_BY_STRING)

local EconomyCatalog = {
	Tools = TOOLS,
	ToolOrder = TOOL_ORDER,
	Recipes = RECIPES,
	RecipeOrder = RECIPE_ORDER,
	StarterInventory = STARTER_INVENTORY,
	BaseMaxCarryWeight = BASE_MAX_CARRY_WEIGHT,
}

function EconomyCatalog.IsValidToolId(value: unknown): boolean
	if typeof(value) ~= "string" then
		return false
	end
	return TOOL_BY_STRING[value] ~= nil
end

function EconomyCatalog.IsValidRecipeId(value: unknown): boolean
	if typeof(value) ~= "string" then
		return false
	end
	return RECIPE_BY_STRING[value] ~= nil
end

function EconomyCatalog.TryGetTool(toolId: string): Types.ToolDef?
	return TOOL_BY_STRING[toolId]
end

function EconomyCatalog.TryGetRecipe(recipeId: string): Types.RecipeDef?
	return RECIPE_BY_STRING[recipeId]
end

return table.freeze(EconomyCatalog)