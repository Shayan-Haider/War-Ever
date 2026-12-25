--!strict
-- src/StarterPlayer/StarterPlayerScripts/ClientState.luau
-- Milestone 0.5.5: Shared client state bus for EconomyHUD, BuildController, and UnitController.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Types = require(ReplicatedStorage.Shared.Types)

export type ActiveMode =
	"None"
	| "Place"
	| "Demolish"
	| "SaveBP"
	| "StampBP"
	| "UnitDeploy"
	| "UnitMove"

export type BagTab =
	"Resources"
	| "Tools"
	| "Blocks"
	| "Blueprints"
	| "Units"

export type QuickSlotKind = "Tool" | "Block" | "Blueprint" | "Unit"

export type QuickSlotItem = {
	Kind: QuickSlotKind,
	Id: string,
	Label: string,
	MaterialId: Types.MaterialId?,
}

export type ToastPayload = {
	Message: string,
	IsError: boolean,
	Timestamp: number,
}

export type ChangeListener = (eventName: string) -> ()

local GRID_SNAP_STEPS: { number } = { 2, 1, 0.5, 0.25 }
local MAX_QUICK_SLOTS = 8

local VALID_COMPONENTS: { [string]: Types.ComponentId } = {
	Foundation = "Foundation" :: Types.ComponentId,
	Beam = "Beam" :: Types.ComponentId,
	Wall = "Wall" :: Types.ComponentId,
	Floor = "Floor" :: Types.ComponentId,
	Roof = "Roof" :: Types.ComponentId,
	UnitCore = "UnitCore" :: Types.ComponentId,
	Wheel = "Wheel" :: Types.ComponentId,
	CargoCrate = "CargoCrate" :: Types.ComponentId,
}

local listeners: { ChangeListener } = {}

local function notify(eventName: string)
	local count = #listeners
	for i = 1, count do
		local cb = listeners[i]
		if cb ~= nil then
			cb(eventName)
		end
	end
end

local function normalizeDegrees(deg: number): number
	local mod = deg % 360
	if mod < 0 then
		mod += 360
	end
	return mod
end

local defaultQuickSlots: { [number]: QuickSlotItem? } = {
	[1] = {
		Kind = "Tool" :: QuickSlotKind,
		Id = "BareHands",
		Label = "Hands",
		MaterialId = nil,
	},
	[2] = {
		Kind = "Block" :: QuickSlotKind,
		Id = "Foundation",
		Label = "Found",
		MaterialId = "WoodLog" :: Types.MaterialId,
	},
	[3] = {
		Kind = "Block" :: QuickSlotKind,
		Id = "Wall",
		Label = "Wall",
		MaterialId = "WoodPlank" :: Types.MaterialId,
	},
	[4] = {
		Kind = "Block" :: QuickSlotKind,
		Id = "Floor",
		Label = "Floor",
		MaterialId = "WoodPlank" :: Types.MaterialId,
	},
	[5] = {
		Kind = "Block" :: QuickSlotKind,
		Id = "UnitCore",
		Label = "Core",
		MaterialId = "WoodLog" :: Types.MaterialId,
	},
	[6] = {
		Kind = "Block" :: QuickSlotKind,
		Id = "Wheel",
		Label = "Wheel",
		MaterialId = "WoodLog" :: Types.MaterialId,
	},
	[7] = {
		Kind = "Block" :: QuickSlotKind,
		Id = "CargoCrate",
		Label = "Crate",
		MaterialId = "WoodLog" :: Types.MaterialId,
	},
	[8] = nil,
}

local ClientState = {
	GridSnapSteps = GRID_SNAP_STEPS,
	MaxQuickSlots = MAX_QUICK_SLOTS,

	Mode = "None" :: ActiveMode,
	BagOpen = false :: boolean,
	BagTab = "Resources" :: BagTab,

	SelectedComponentId = "Foundation" :: Types.ComponentId,
	SelectedMaterialId = "WoodLog" :: Types.MaterialId,
	SelectedBlueprintId = nil :: string?,
	SelectedUnitId = nil :: string?,

	RotY = 0 :: number,
	GridSnapIndex = 1 :: number,
	CenterSnap = true :: boolean,

	QuickSlots = defaultQuickSlots :: { [number]: QuickSlotItem? },
	ActiveSlotIndex = 1 :: number?,

	Economy = nil :: Types.PlayerEconomySnapshot?,
	Blueprints = {} :: { Types.BlueprintData },
	Units = {} :: { Types.UnitSnapshot },

	LastToast = nil :: ToastPayload?,
}

function ClientState.OnChanged(callback: ChangeListener): () -> ()
	table.insert(listeners, callback)
	local active = true
	return function()
		if not active then
			return
		end
		active = false
		local idx = table.find(listeners, callback)
		if idx ~= nil then
			table.remove(listeners, idx)
		end
	end
end

function ClientState.GetGridSnapSize(): number
	local step = GRID_SNAP_STEPS[ClientState.GridSnapIndex]
	if step ~= nil then
		return step
	end
	return 2
end

function ClientState.SetMode(mode: ActiveMode)
	local bagClosed = false
	if mode ~= "None" and ClientState.BagOpen then
		ClientState.BagOpen = false
		bagClosed = true
	end
	if ClientState.Mode == mode and not bagClosed then
		return
	end
	ClientState.Mode = mode
	if bagClosed then
		notify("Bag")
	end
	notify("Mode")
end

function ClientState.SetBagOpen(open: boolean, tab: BagTab?)
	local changed = false
	if tab ~= nil and ClientState.BagTab ~= tab then
		ClientState.BagTab = tab
		changed = true
	end
	if ClientState.BagOpen ~= open then
		ClientState.BagOpen = open
		changed = true
	end
	if changed then
		notify("Bag")
	end
end

function ClientState.SetBagTab(tab: BagTab)
	if ClientState.BagTab == tab then
		return
	end
	ClientState.BagTab = tab
	notify("Bag")
end

function ClientState.SetSelectedBlock(componentId: Types.ComponentId, materialId: Types.MaterialId?)
	ClientState.SelectedComponentId = componentId
	if materialId ~= nil then
		ClientState.SelectedMaterialId = materialId
	end
	notify("Selection")
end

function ClientState.SetSelectedMaterial(materialId: Types.MaterialId)
	if ClientState.SelectedMaterialId == materialId then
		return
	end
	ClientState.SelectedMaterialId = materialId
	notify("Selection")
end

function ClientState.SetSelectedBlueprint(blueprintId: string?)
	ClientState.SelectedBlueprintId = blueprintId
	notify("Selection")
end

function ClientState.SetSelectedUnit(unitId: string?)
	ClientState.SelectedUnitId = unitId
	notify("Selection")
end

function ClientState.SetRotY(degrees: number)
	local nextRot = normalizeDegrees(degrees)
	if ClientState.RotY == nextRot then
		return
	end
	ClientState.RotY = nextRot
	notify("Transform")
end

function ClientState.StepRotY(deltaDegrees: number)
	ClientState.SetRotY(ClientState.RotY + deltaDegrees)
end

function ClientState.CycleGridSnap()
	local nextIndex = ClientState.GridSnapIndex + 1
	if nextIndex > #GRID_SNAP_STEPS then
		nextIndex = 1
	end
	ClientState.GridSnapIndex = nextIndex
	notify("Transform")
end

function ClientState.ToggleCenterSnap()
	ClientState.CenterSnap = not ClientState.CenterSnap
	notify("Transform")
end

function ClientState.SetQuickSlot(slotIndex: number, item: QuickSlotItem?)
	if slotIndex < 1 or slotIndex > MAX_QUICK_SLOTS or slotIndex % 1 ~= 0 then
		return
	end
	ClientState.QuickSlots[slotIndex] = item
	notify("QuickSlots")
end

function ClientState.ActivateQuickSlot(slotIndex: number): QuickSlotItem?
	if slotIndex < 1 or slotIndex > MAX_QUICK_SLOTS or slotIndex % 1 ~= 0 then
		return nil
	end

	local item: QuickSlotItem? = ClientState.QuickSlots[slotIndex]
	if item == nil then
		return nil
	end

	ClientState.ActiveSlotIndex = slotIndex
	if ClientState.BagOpen then
		ClientState.BagOpen = false
		notify("Bag")
	end

	if item.Kind == "Tool" then
		ClientState.Mode = "None"
	elseif item.Kind == "Block" then
		local matched: Types.ComponentId? = VALID_COMPONENTS[item.Id]
		if matched ~= nil then
			ClientState.SelectedComponentId = matched
		end
		local matId: Types.MaterialId? = item.MaterialId
		if matId ~= nil then
			ClientState.SelectedMaterialId = matId
		end
		ClientState.Mode = "Place"
	elseif item.Kind == "Blueprint" then
		ClientState.SelectedBlueprintId = item.Id
		ClientState.Mode = "StampBP"
	elseif item.Kind == "Unit" then
		ClientState.SelectedUnitId = item.Id
		ClientState.Mode = "UnitMove"
	end

	notify("Selection")
	notify("QuickSlots")
	notify("Mode")
	notify("SlotActivated")
	return item
end

function ClientState.SetEconomy(snapshot: Types.PlayerEconomySnapshot)
	ClientState.Economy = snapshot
	notify("Economy")
end

function ClientState.SetBlueprints(list: { Types.BlueprintData })
	ClientState.Blueprints = list
	if ClientState.SelectedBlueprintId ~= nil then
		local stillExists = false
		for i = 1, #list do
			if list[i].BlueprintId == ClientState.SelectedBlueprintId then
				stillExists = true
				break
			end
		end
		if not stillExists then
			ClientState.SelectedBlueprintId = nil
		end
	end
	notify("Blueprints")
end

function ClientState.SetUnits(list: { Types.UnitSnapshot })
	ClientState.Units = list
	if ClientState.SelectedUnitId ~= nil then
		local stillExists = false
		for i = 1, #list do
			if list[i].UnitId == ClientState.SelectedUnitId then
				stillExists = true
				break
			end
		end
		if not stillExists then
			ClientState.SelectedUnitId = nil
		end
	end
	notify("Units")
end

function ClientState.ShowToast(message: string, isError: boolean?)
	ClientState.LastToast = {
		Message = message,
		IsError = isError == true,
		Timestamp = os.clock(),
	}
	notify("Toast")
end

return ClientState
