--!strict
-- src/ServerScriptService/InventoryService.luau
-- Server-authoritative per-player inventory, carry weight, and tool ownership service for War-Ever (Prototype 0.2).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local EconomyCatalog = require(ReplicatedStorage.Shared.EconomyCatalog)

type PlayerState = {
	Inventory: Types.InventoryMap,
	OwnedTools: { [Types.ToolId]: boolean },
	EquippedTool: Types.ToolId,
	MaxCarryWeight: number,
}

local WEIGHT_EPSILON = 1e-9
local ALL_MATERIAL_IDS: { Types.MaterialId } = MaterialCatalog.GetAllIds()
local TOOL_ORDER: { Types.ToolId } = EconomyCatalog.ToolOrder

local remotesInst: Instance? = ReplicatedStorage:WaitForChild("Remotes", 15)
if remotesInst == nil or not remotesInst:IsA("Folder") then
	error("[War-Ever][InventoryService] Missing ReplicatedStorage.Remotes Folder")
end

local economyUpdatedInst: Instance? = remotesInst:WaitForChild("EconomyUpdated", 15)
if economyUpdatedInst == nil or not economyUpdatedInst:IsA("RemoteEvent") then
	error("[War-Ever][InventoryService] Missing ReplicatedStorage.Remotes.EconomyUpdated RemoteEvent")
end

local EconomyUpdatedRemote: RemoteEvent = economyUpdatedInst

local playerStates: { [Player]: PlayerState? } = {}

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) < math.huge
end

local function roundToOneDecimal(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

local function computeRawCarryWeight(inventory: Types.InventoryMap): number
	local total = 0
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local qty: number? = inventory[matId]
		if qty ~= nil and qty > 0 then
			total += qty * MaterialCatalog.Get(matId).Density
		end
	end
	return total
end

local function createInitialState(): PlayerState
	local inventory: Types.InventoryMap = {}
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local starterQty: number? = EconomyCatalog.StarterInventory[matId]
		inventory[matId] = if starterQty ~= nil then starterQty else 0
	end

	local ownedTools: { [Types.ToolId]: boolean } = {}
	for i = 1, #TOOL_ORDER do
		local toolId: Types.ToolId = TOOL_ORDER[i]
		ownedTools[toolId] = (toolId == "BareHands")
	end

	return {
		Inventory = inventory,
		OwnedTools = ownedTools,
		EquippedTool = "BareHands",
		MaxCarryWeight = EconomyCatalog.BaseMaxCarryWeight,
	}
end

local function buildSnapshot(state: PlayerState): Types.PlayerEconomySnapshot
	local inventoryCopy: Types.InventoryMap = {}
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local qty: number? = state.Inventory[matId]
		inventoryCopy[matId] = if qty ~= nil then qty else 0
	end

	local ownedToolsCopy: { [Types.ToolId]: boolean } = {}
	for i = 1, #TOOL_ORDER do
		local toolId: Types.ToolId = TOOL_ORDER[i]
		local owned: boolean? = state.OwnedTools[toolId]
		ownedToolsCopy[toolId] = (owned == true)
	end

	return {
		Inventory = inventoryCopy,
		EquippedTool = state.EquippedTool,
		OwnedTools = ownedToolsCopy,
		CarryWeight = roundToOneDecimal(computeRawCarryWeight(state.Inventory)),
		MaxCarryWeight = state.MaxCarryWeight,
	}
end

local function getOrCreateState(player: Player): PlayerState?
	local existing = playerStates[player]
	if existing ~= nil then
		return existing
	end
	if player.Parent ~= Players then
		return nil
	end

	local created = createInitialState()
	playerStates[player] = created
	return created
end

local function broadcastSnapshot(player: Player, state: PlayerState): ()
	if player.Parent ~= Players then
		return
	end
	EconomyUpdatedRemote:FireClient(player, buildSnapshot(state))
end

local function initializePlayer(player: Player): ()
	local state = getOrCreateState(player)
	if state ~= nil then
		broadcastSnapshot(player, state)
	end
end

Players.PlayerAdded:Connect(initializePlayer)

Players.PlayerRemoving:Connect(function(player: Player)
	playerStates[player] = nil
end)

local existingPlayers = Players:GetPlayers()
for i = 1, #existingPlayers do
	initializePlayer(existingPlayers[i])
end

local InventoryService = {}

function InventoryService.GetSnapshot(player: Player): Types.PlayerEconomySnapshot
	local state = getOrCreateState(player)
	if state == nil then
		return buildSnapshot(createInitialState())
	end
	return buildSnapshot(state)
end

function InventoryService.GetCarryWeight(player: Player): number
	local state = getOrCreateState(player)
	if state == nil then
		return 0
	end
	return roundToOneDecimal(computeRawCarryWeight(state.Inventory))
end

function InventoryService.GetMaterialCount(player: Player, matId: Types.MaterialId): number
	local state = getOrCreateState(player)
	if state == nil then
		return 0
	end
	local qty: number? = state.Inventory[matId]
	return if qty ~= nil then qty else 0
end

function InventoryService.GetEquippedTool(player: Player): Types.ToolId
	local state = getOrCreateState(player)
	if state == nil then
		return "BareHands"
	end
	return state.EquippedTool
end

function InventoryService.OwnsTool(player: Player, toolId: Types.ToolId): boolean
	local state = getOrCreateState(player)
	if state == nil then
		return false
	end
	local owned: boolean? = state.OwnedTools[toolId]
	return owned == true
end

function InventoryService.AddMaterial(player: Player, matId: Types.MaterialId, amount: number): (number, boolean)
	local state = getOrCreateState(player)
	if state == nil then
		return 0, false
	end

	if not isFiniteNumber(amount) then
		return 0, false
	end
	local requested = math.floor(amount)
	if requested <= 0 then
		return 0, false
	end

	local matDef = MaterialCatalog.Get(matId)
	local currentWeight = computeRawCarryWeight(state.Inventory)
	local remainingWeight = state.MaxCarryWeight - currentWeight

	if remainingWeight <= 0 then
		return 0, true
	end

	local maxFit = math.floor((remainingWeight + WEIGHT_EPSILON) / matDef.Density)
	if maxFit <= 0 then
		return 0, true
	end

	local added = math.min(requested, maxFit)
	local hitWeightCap = added < requested

	local currentQty: number? = state.Inventory[matId]
	state.Inventory[matId] = (if currentQty ~= nil then currentQty else 0) + added

	broadcastSnapshot(player, state)
	return added, hitWeightCap
end

function InventoryService.HasMaterials(player: Player, costMap: { [Types.MaterialId]: number }): boolean
	local state = getOrCreateState(player)
	if state == nil then
		return false
	end

	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local required: number? = costMap[matId]
		if required ~= nil then
			if not isFiniteNumber(required) or required < 0 or required % 1 ~= 0 then
				return false
			end
			if required > 0 then
				local owned: number? = state.Inventory[matId]
				if (if owned ~= nil then owned else 0) < required then
					return false
				end
			end
		end
	end

	return true
end

function InventoryService.CanFitAfterConsume(
	player: Player,
	costMap: { [Types.MaterialId]: number },
	outputMatId: Types.MaterialId,
	outputAmount: number
): boolean
	local state = getOrCreateState(player)
	if state == nil then
		return false
	end

	if not isFiniteNumber(outputAmount) or outputAmount < 0 or outputAmount % 1 ~= 0 then
		return false
	end

	local consumedWeight = 0
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local required: number? = costMap[matId]
		if required ~= nil and required > 0 then
			consumedWeight += required * MaterialCatalog.Get(matId).Density
		end
	end

	local currentWeight = computeRawCarryWeight(state.Inventory)
	local addedWeight = outputAmount * MaterialCatalog.Get(outputMatId).Density
	local projectedWeight = (currentWeight - consumedWeight) + addedWeight

	return projectedWeight <= (state.MaxCarryWeight + WEIGHT_EPSILON)
end

function InventoryService.ConsumeMaterials(player: Player, costMap: { [Types.MaterialId]: number }): boolean
	local state = getOrCreateState(player)
	if state == nil then
		return false
	end

	-- Pass 1: Validate every required input before mutating state (strictly atomic).
	local hasAnyCost = false
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local required: number? = costMap[matId]
		if required ~= nil then
			if not isFiniteNumber(required) or required < 0 or required % 1 ~= 0 then
				return false
			end
			if required > 0 then
				hasAnyCost = true
				local owned: number? = state.Inventory[matId]
				if (if owned ~= nil then owned else 0) < required then
					return false
				end
			end
		end
	end

	if not hasAnyCost then
		return true
	end

	-- Pass 2: Deduct all validated costs.
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local required: number? = costMap[matId]
		if required ~= nil and required > 0 then
			local owned: number? = state.Inventory[matId]
			state.Inventory[matId] = (if owned ~= nil then owned else 0) - required
		end
	end

	broadcastSnapshot(player, state)
	return true
end

function InventoryService.UnlockTool(player: Player, toolId: Types.ToolId): boolean
	local state = getOrCreateState(player)
	if state == nil then
		return false
	end

	local alreadyOwned: boolean? = state.OwnedTools[toolId]
	if alreadyOwned == true then
		return false
	end

	state.OwnedTools[toolId] = true
	broadcastSnapshot(player, state)
	return true
end

function InventoryService.EquipTool(player: Player, toolId: Types.ToolId): Types.ActionResult
	local state = getOrCreateState(player)
	if state == nil then
		return {
			Success = false,
			Message = "Player session unavailable.",
		}
	end

	local toolDef = EconomyCatalog.Tools[toolId]
	local owned: boolean? = state.OwnedTools[toolId]
	if owned ~= true then
		return {
			Success = false,
			Message = `You do not own {toolDef.DisplayName}.`,
		}
	end

	if state.EquippedTool == toolId then
		return {
			Success = true,
			Message = `{toolDef.DisplayName} is already equipped.`,
		}
	end

	state.EquippedTool = toolId
	broadcastSnapshot(player, state)
	return {
		Success = true,
		Message = `Equipped {toolDef.DisplayName}.`,
	}
end

return table.freeze(InventoryService)