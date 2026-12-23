--!strict
-- src/ServerScriptService/ResourceSystem.server.luau
-- Server-authoritative harvesting, depletion/respawn, Starter Workshop prompt binding,
-- and strictly validated economy RemoteFunction handlers for War-Ever (Prototype 0.2).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local EconomyCatalog = require(ReplicatedStorage.Shared.EconomyCatalog)
local InventoryService = require(script.Parent.InventoryService)

type SavedPartVisual = {
	Part: BasePart,
	Transparency: number,
	CanCollide: boolean,
}

local HARVEST_DEBOUNCE_SECONDS = 0.35
local INTERACT_DISTANCE_BUFFER = 6
local WORKSHOP_CRAFT_MAX_DISTANCE = 28
local BASE_HIT_DAMAGE = 20
local DEPLETED_TRANSPARENCY = 0.85

local function waitForFolder(parent: Instance, folderName: string): Folder
	local inst: Instance? = parent:WaitForChild(folderName, 15)
	if inst == nil or not inst:IsA("Folder") then
		error(`[War-Ever][ResourceSystem] Missing Folder '{folderName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteEvent(parent: Instance, remoteName: string): RemoteEvent
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteEvent") then
		error(`[War-Ever][ResourceSystem] Missing RemoteEvent '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local function waitForRemoteFunction(parent: Instance, remoteName: string): RemoteFunction
	local inst: Instance? = parent:WaitForChild(remoteName, 15)
	if inst == nil or not inst:IsA("RemoteFunction") then
		error(`[War-Ever][ResourceSystem] Missing RemoteFunction '{remoteName}' under {parent:GetFullName()}`)
	end
	return inst
end

local remotesFolder = waitForFolder(ReplicatedStorage, "Remotes")
local kingdomWorldFolder = waitForFolder(Workspace, "KingdomWorld")
local resourceNodesFolder = waitForFolder(Workspace, "ResourceNodes")

local ToastNotificationRemote = waitForRemoteEvent(remotesFolder, "ToastNotification")
local OpenWorkshopUIRemote = waitForRemoteEvent(remotesFolder, "OpenWorkshopUI")

local GetEconomySnapshotRemote = waitForRemoteFunction(remotesFolder, "GetEconomySnapshot")
local ProcessRecipeRemote = waitForRemoteFunction(remotesFolder, "ProcessRecipe")
local EquipToolRemote = waitForRemoteFunction(remotesFolder, "EquipTool")

local lastHarvestTime: { [Player]: number? } = {}
local boundResourceNodes: { [Model]: boolean? } = {}
local boundWorkshops: { [Model]: boolean? } = {}

local function isFiniteNumber(value: number): boolean
	return value == value and math.abs(value) < math.huge
end

local function readStringAttribute(inst: Instance, attrName: string): string?
	local raw: unknown = inst:GetAttribute(attrName)
	if typeof(raw) == "string" then
		return raw
	end
	return nil
end

local function readNumberAttribute(inst: Instance, attrName: string): number?
	local raw: unknown = inst:GetAttribute(attrName)
	if typeof(raw) == "number" and isFiniteNumber(raw) then
		return raw
	end
	return nil
end

local function readBooleanAttribute(inst: Instance, attrName: string): boolean?
	local raw: unknown = inst:GetAttribute(attrName)
	if typeof(raw) == "boolean" then
		return raw
	end
	return nil
end

local function parseNodeType(raw: string): Types.NodeType?
	if raw == "Tree" then
		return "Tree"
	elseif raw == "Boulder" then
		return "Boulder"
	elseif raw == "IronVein" then
		return "IronVein"
	elseif raw == "CoalDeposit" then
		return "CoalDeposit"
	end
	return nil
end

local function parseMaterialId(raw: string): Types.MaterialId?
	local def = MaterialCatalog.TryGet(raw)
	if def ~= nil then
		return def.Id
	end
	return nil
end

local function getAliveRootPosition(player: Player): Vector3?
	local character = player.Character
	if character == nil then
		return nil
	end

	local humanoidInst: Instance? = character:FindFirstChildOfClass("Humanoid")
	if humanoidInst == nil or not humanoidInst:IsA("Humanoid") or humanoidInst.Health <= 0 then
		return nil
	end

	local rootInst: Instance? = character:FindFirstChild("HumanoidRootPart")
	if rootInst == nil or not rootInst:IsA("BasePart") then
		return nil
	end

	return rootInst.Position
end

local function findInteractPrompt(model: Model): ProximityPrompt?
	local named: Instance? = model:FindFirstChild("InteractPrompt", true)
	if named ~= nil and named:IsA("ProximityPrompt") then
		return named
	end
	local fallback: Instance? = model:FindFirstChildWhichIsA("ProximityPrompt", true)
	if fallback ~= nil and fallback:IsA("ProximityPrompt") then
		return fallback
	end
	return nil
end

local function getPromptWorldPosition(prompt: ProximityPrompt, fallbackModel: Model): Vector3
	local promptParent = prompt.Parent
	if promptParent ~= nil then
		if promptParent:IsA("Attachment") then
			return promptParent.WorldPosition
		elseif promptParent:IsA("BasePart") then
			return promptParent.Position
		end
	end
	return fallbackModel:GetPivot().Position
end

local function sendToast(player: Player, message: string): ()
	if player.Parent ~= Players then
		return
	end
	ToastNotificationRemote:FireClient(player, message)
end

local function snapshotModelPartVisuals(model: Model): { SavedPartVisual }
	local saved: { SavedPartVisual } = {}
	local descendants = model:GetDescendants()
	for i = 1, #descendants do
		local desc = descendants[i]
		if desc:IsA("BasePart") then
			table.insert(saved, {
				Part = desc,
				Transparency = desc.Transparency,
				CanCollide = desc.CanCollide,
			})
		end
	end
	return saved
end

local function setNodeDepletedVisuals(savedParts: { SavedPartVisual }, depleted: boolean): ()
	for i = 1, #savedParts do
		local entry = savedParts[i]
		if entry.Part.Parent ~= nil then
			if depleted then
				entry.Part.Transparency = math.max(entry.Transparency, DEPLETED_TRANSPARENCY)
				entry.Part.CanCollide = false
			else
				entry.Part.Transparency = entry.Transparency
				entry.Part.CanCollide = entry.CanCollide
			end
		end
	end
end

local function handleResourceHarvest(
	player: Player,
	nodeModel: Model,
	prompt: ProximityPrompt,
	savedParts: { SavedPartVisual }
): ()
	if not nodeModel:IsDescendantOf(Workspace) then
		return
	end

	-- Per-player harvest debounce (0.35s).
	local now = os.clock()
	local previousTime = lastHarvestTime[player]
	if previousTime ~= nil and (now - previousTime) < HARVEST_DEBOUNCE_SECONDS then
		return
	end

	-- Already depleted guard.
	if readBooleanAttribute(nodeModel, "IsDepleted") == true then
		return
	end

	-- Server-side character & distance check (<= InteractDistance + 6).
	local rootPos = getAliveRootPosition(player)
	if rootPos == nil then
		return
	end

	local promptPos = getPromptWorldPosition(prompt, nodeModel)
	local maxAllowedDistance = prompt.MaxActivationDistance + INTERACT_DISTANCE_BUFFER
	if (rootPos - promptPos).Magnitude > maxAllowedDistance then
		return
	end

	-- Read and validate 0.1 ModelFactory attributes.
	local rawNodeType = readStringAttribute(nodeModel, "NodeType")
	local rawYieldMaterial = readStringAttribute(nodeModel, "YieldMaterial")
	local maxHealth = readNumberAttribute(nodeModel, "MaxHealth")
	local baseYield = readNumberAttribute(nodeModel, "BaseYield")
	local respawnSeconds = readNumberAttribute(nodeModel, "RespawnSeconds")
	local displayName = readStringAttribute(nodeModel, "DisplayName") or nodeModel.Name

	if rawNodeType == nil or rawYieldMaterial == nil or maxHealth == nil or maxHealth <= 0 then
		return
	end

	local nodeType: Types.NodeType? = parseNodeType(rawNodeType)
	local yieldMaterial: Types.MaterialId? = parseMaterialId(rawYieldMaterial)
	if nodeType == nil or yieldMaterial == nil then
		return
	end

	local resolvedBaseYield = if baseYield ~= nil and baseYield > 0 then baseYield else 1
	local resolvedRespawn = if respawnSeconds ~= nil and respawnSeconds > 0 then respawnSeconds else 90

	local currentHealthAttr = readNumberAttribute(nodeModel, "CurrentHealth")
		or readNumberAttribute(nodeModel, "Health")
		or maxHealth
	if currentHealthAttr <= 0 then
		return
	end

	-- Check carry capacity before damaging the node so full players never waste node health.
	local matDef = MaterialCatalog.Get(yieldMaterial)
	local snapshot = InventoryService.GetSnapshot(player)
	if (snapshot.MaxCarryWeight - snapshot.CarryWeight) + 1e-6 < matDef.Density then
		lastHarvestTime[player] = now
		sendToast(player, "Inventory full! Drop off or craft at the Workshop.")
		return
	end

	lastHarvestTime[player] = now

	local equippedToolId: Types.ToolId = InventoryService.GetEquippedTool(player)
	local toolDef = EconomyCatalog.Tools[equippedToolId]
	local effectiveness: number? = toolDef.EffectiveAgainst[nodeType]
	local resolvedEffectiveness = if effectiveness ~= nil then effectiveness else 1.0

	local damage = math.max(1, math.round(BASE_HIT_DAMAGE * toolDef.HarvestDamage * resolvedEffectiveness))
	local appliedDamage = math.min(currentHealthAttr, damage)
	local newHealth = math.max(0, currentHealthAttr - appliedDamage)

	local damageFraction = math.clamp(appliedDamage / maxHealth, 0, 1)
	local yieldToAward = math.max(1, math.round(resolvedBaseYield * toolDef.YieldMultiplier * damageFraction))

	local added, hitWeightCap = InventoryService.AddMaterial(player, yieldMaterial, yieldToAward)

	nodeModel:SetAttribute("CurrentHealth", newHealth)
	nodeModel:SetAttribute("Health", newHealth)

	if newHealth <= 0 then
		nodeModel:SetAttribute("IsDepleted", true)
		prompt.Enabled = false
		prompt.ObjectText = displayName
		setNodeDepletedVisuals(savedParts, true)

		if added > 0 then
			if hitWeightCap then
				sendToast(player, `+{added} {matDef.DisplayName} (Carry weight full)`)
			else
				sendToast(player, `+{added} {matDef.DisplayName} ({displayName} depleted)`)
			end
		elseif hitWeightCap then
			sendToast(player, "Carry weight limit reached!")
		end

		task.delay(resolvedRespawn, function()
			if not nodeModel:IsDescendantOf(Workspace) then
				return
			end
			nodeModel:SetAttribute("CurrentHealth", maxHealth)
			nodeModel:SetAttribute("Health", maxHealth)
			nodeModel:SetAttribute("IsDepleted", false)
			setNodeDepletedVisuals(savedParts, false)
			if prompt:IsDescendantOf(nodeModel) then
				prompt.ObjectText = displayName
				prompt.Enabled = true
			end
		end)
	else
		prompt.ObjectText = `{displayName} ({math.ceil(newHealth)}/{math.ceil(maxHealth)})`
		if added > 0 then
			if hitWeightCap then
				sendToast(player, `+{added} {matDef.DisplayName} (Carry weight full)`)
			else
				sendToast(player, `+{added} {matDef.DisplayName}`)
			end
		elseif hitWeightCap then
			sendToast(player, "Carry weight limit reached!")
		end
	end
end

local function bindResourceNode(child: Instance): ()
	if not child:IsA("Model") then
		return
	end
	if boundResourceNodes[child] == true then
		return
	end

	local prompt = findInteractPrompt(child)
	if prompt == nil then
		return
	end

	boundResourceNodes[child] = true

	-- Ensure CurrentHealth mirrors 0.1 ModelFactory's Health/MaxHealth attribute on bind.
	local maxHealth = readNumberAttribute(child, "MaxHealth")
	if maxHealth ~= nil and readNumberAttribute(child, "CurrentHealth") == nil then
		local existingHealth = readNumberAttribute(child, "Health") or maxHealth
		child:SetAttribute("CurrentHealth", existingHealth)
	end

	local savedParts = snapshotModelPartVisuals(child)

	prompt.Triggered:Connect(function(player: Player)
		handleResourceHarvest(player, child, prompt, savedParts)
	end)

	child.Destroying:Connect(function()
		boundResourceNodes[child] = nil
	end)
end

local function bindStarterWorkshop(child: Instance): ()
	if not child:IsA("Model") then
		return
	end
	if child.Name ~= "StarterWorkshop" and readStringAttribute(child, "StructureType") ~= "StarterWorkshop" then
		return
	end
	if boundWorkshops[child] == true then
		return
	end

	local prompt = findInteractPrompt(child)
	if prompt == nil then
		return
	end

	boundWorkshops[child] = true
	prompt.ActionText = "Open Workshop"

	prompt.Triggered:Connect(function(player: Player)
		local rootPos = getAliveRootPosition(player)
		if rootPos == nil then
			return
		end
		local promptPos = getPromptWorldPosition(prompt, child)
		if (rootPos - promptPos).Magnitude > (prompt.MaxActivationDistance + INTERACT_DISTANCE_BUFFER) then
			return
		end
		OpenWorkshopUIRemote:FireClient(player)
	end)

	child.Destroying:Connect(function()
		boundWorkshops[child] = nil
	end)
end

local function isPlayerNearWorkshop(player: Player): boolean
	local rootPos = getAliveRootPosition(player)
	if rootPos == nil then
		return false
	end

	local workshopInst: Instance? = kingdomWorldFolder:FindFirstChild("StarterWorkshop")
	if workshopInst == nil or not workshopInst:IsA("Model") then
		return false
	end

	local workshopPos = workshopInst:GetPivot().Position
	return (rootPos - workshopPos).Magnitude <= WORKSHOP_CRAFT_MAX_DISTANCE
end

-- === Bind Existing & Future Resource Nodes and Starter Workshop ===
local existingNodes = resourceNodesFolder:GetChildren()
for i = 1, #existingNodes do
	bindResourceNode(existingNodes[i])
end
resourceNodesFolder.ChildAdded:Connect(bindResourceNode)

local existingLandmarks = kingdomWorldFolder:GetChildren()
for i = 1, #existingLandmarks do
	bindStarterWorkshop(existingLandmarks[i])
end
kingdomWorldFolder.ChildAdded:Connect(bindStarterWorkshop)

Players.PlayerRemoving:Connect(function(player: Player)
	lastHarvestTime[player] = nil
end)

-- === Strictly Validated RemoteFunction Handlers ===
GetEconomySnapshotRemote.OnServerInvoke = function(player: Player): Types.PlayerEconomySnapshot
	return InventoryService.GetSnapshot(player)
end

ProcessRecipeRemote.OnServerInvoke = function(player: Player, rawRecipeId: unknown): Types.ActionResult
	if typeof(rawRecipeId) ~= "string" or not EconomyCatalog.IsValidRecipeId(rawRecipeId) then
		return {
			Success = false,
			Message = "Invalid recipe request.",
		}
	end

	local recipe = EconomyCatalog.TryGetRecipe(rawRecipeId)
	if recipe == nil then
		return {
			Success = false,
			Message = "Unknown recipe.",
		}
	end

	if not isPlayerNearWorkshop(player) then
		return {
			Success = false,
			Message = "Move closer to the Starter Workshop to craft.",
		}
	end

	if recipe.Category == "Tool" then
		local outputTool: Types.ToolId? = recipe.OutputTool
		if outputTool == nil then
			return {
				Success = false,
				Message = "Recipe configuration error.",
			}
		end

		local toolDef = EconomyCatalog.Tools[outputTool]
		if InventoryService.OwnsTool(player, outputTool) then
			return {
				Success = false,
				Message = `You already own {toolDef.DisplayName}.`,
			}
		end

		if not InventoryService.HasMaterials(player, recipe.Inputs) then
			return {
				Success = false,
				Message = "Insufficient materials.",
			}
		end

		local consumed = InventoryService.ConsumeMaterials(player, recipe.Inputs)
		if not consumed then
			return {
				Success = false,
				Message = "Insufficient materials.",
			}
		end

		InventoryService.UnlockTool(player, outputTool)
		InventoryService.EquipTool(player, outputTool)

		local msg = `Crafted {toolDef.DisplayName}`
		sendToast(player, msg)
		return {
			Success = true,
			Message = msg,
		}
	else
		local outputMaterial: Types.MaterialId? = recipe.OutputMaterial
		local outputAmount = recipe.OutputAmount
		if outputMaterial == nil or outputAmount == nil or outputAmount <= 0 then
			return {
				Success = false,
				Message = "Recipe configuration error.",
			}
		end

		if not InventoryService.HasMaterials(player, recipe.Inputs) then
			return {
				Success = false,
				Message = "Insufficient materials.",
			}
		end

		if not InventoryService.CanFitAfterConsume(player, recipe.Inputs, outputMaterial, outputAmount) then
			return {
				Success = false,
				Message = "Carry weight limit reached for output.",
			}
		end

		local consumed = InventoryService.ConsumeMaterials(player, recipe.Inputs)
		if not consumed then
			return {
				Success = false,
				Message = "Insufficient materials.",
			}
		end

		local added = InventoryService.AddMaterial(player, outputMaterial, outputAmount)
		local outMatDef = MaterialCatalog.Get(outputMaterial)
		local msg = `+{added} {outMatDef.DisplayName}`
		sendToast(player, msg)
		return {
			Success = true,
			Message = msg,
		}
	end
end

EquipToolRemote.OnServerInvoke = function(player: Player, rawToolId: unknown): Types.ActionResult
	if typeof(rawToolId) ~= "string" or not EconomyCatalog.IsValidToolId(rawToolId) then
		return {
			Success = false,
			Message = "Invalid tool request.",
		}
	end

	local toolDef = EconomyCatalog.TryGetTool(rawToolId)
	if toolDef == nil then
		return {
			Success = false,
			Message = "Unknown tool.",
		}
	end

	local toolId: Types.ToolId = toolDef.Id
	return InventoryService.EquipTool(player, toolId)
end

print("[War-Ever] ResourceSystem 0.2 active")