--!strict
-- src/ReplicatedStorage/Shared/UnitStatsCalculator.luau
-- Pure deterministic stat and cargo-weight calculator for modular units (Prototype 0.5).
-- Zero Workspace mutation; shared by UnitService and client UI.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Types = require(ReplicatedStorage.Shared.Types)
local MaterialCatalog = require(ReplicatedStorage.Shared.MaterialCatalog)
local ComponentCatalog = require(ReplicatedStorage.Shared.ComponentCatalog)

local ALL_MATERIAL_IDS: { Types.MaterialId } = {
	"WoodLog" :: Types.MaterialId,
	"WoodPlank" :: Types.MaterialId,
	"Stone" :: Types.MaterialId,
	"StoneBlock" :: Types.MaterialId,
	"ClayBrick" :: Types.MaterialId,
	"IronOre" :: Types.MaterialId,
	"Coal" :: Types.MaterialId,
	"IronIngot" :: Types.MaterialId,
}

local UnitStatsCalculator = {}

function UnitStatsCalculator.ComputeCargoWeight(cargo: Types.InventoryMap?): number
	if cargo == nil then
		return 0
	end

	local totalWeight = 0
	for i = 1, #ALL_MATERIAL_IDS do
		local matId: Types.MaterialId = ALL_MATERIAL_IDS[i]
		local count: number? = cargo[matId]
		if count ~= nil and count > 0 then
			local matDef = MaterialCatalog.TryGet(matId)
			local density = if matDef ~= nil then matDef.Density else 1
			totalWeight += count * density
		end
	end

	return totalWeight
end

function UnitStatsCalculator.ComputeStats(
	assembly: Types.AssemblyData,
	cargo: Types.InventoryMap?
): Types.DerivedUnitStats
	local partCount = 0
	local coreCount = 0
	local wheelCount = 0
	local cargoCrateCount = 0

	local dryMass = 0
	local totalPower = 0
	local totalSpeedBonus = 0
	local cargoCapacity = 0
	local maxIntegrity = 0

	for _, partData in pairs(assembly.Parts) do
		partCount += 1

		if partData.ComponentId == "UnitCore" then
			coreCount += 1
		elseif partData.ComponentId == "Wheel" then
			wheelCount += 1
		elseif partData.ComponentId == "CargoCrate" then
			cargoCrateCount += 1
		end

		local compDef = ComponentCatalog.TryGet(partData.ComponentId)
		local unitStats = if compDef ~= nil then compDef.UnitStats else nil

		if unitStats ~= nil then
			dryMass += unitStats.Mass
			totalPower += unitStats.PowerOutput
			totalSpeedBonus += unitStats.MoveSpeedBonus
			cargoCapacity += unitStats.CargoCapacity
			maxIntegrity += unitStats.StructuralIntegrity
		else
			local matDef = MaterialCatalog.TryGet(partData.MaterialId)
			local density = if matDef ~= nil then matDef.Density else 1
			local volume = partData.Size.X * partData.Size.Y * partData.Size.Z
			dryMass += (volume / 8) * density * 0.5
			maxIntegrity += partData.MaxDurability * 0.25
		end
	end

	local cargoWeight = UnitStatsCalculator.ComputeCargoWeight(cargo)
	local totalMass = dryMass + cargoWeight

	local isMobile = coreCount >= 1 and wheelCount >= 2 and totalPower > 0
	local maxMoveSpeed = 0
	local turnRateDegPerSec = 0

	if isMobile then
		local powerToWeight = totalPower / math.max(totalMass, 1)
		maxMoveSpeed = math.clamp(4 + totalSpeedBonus + powerToWeight * 8, 4, 28)
		turnRateDegPerSec = math.clamp(45 + powerToWeight * 35, 35, 110)
	end

	local statusNote: string
	if coreCount == 0 then
		statusNote = "Missing Unit Core"
	elseif wheelCount < 2 then
		statusNote = "Needs at least 2 Wheels to move"
	elseif totalPower <= 0 then
		statusNote = "Insufficient Power Output"
	else
		statusNote = string.format("Ready | Speed %.1f | Cargo %.1f/%.0f kg", maxMoveSpeed, cargoWeight, cargoCapacity)
	end

	return {
		PartCount = partCount,
		CoreCount = coreCount,
		WheelCount = wheelCount,
		CargoCrateCount = cargoCrateCount,
		DryMass = dryMass,
		CargoWeight = cargoWeight,
		TotalMass = totalMass,
		TotalPower = totalPower,
		MaxMoveSpeed = maxMoveSpeed,
		TurnRateDegPerSec = turnRateDegPerSec,
		CargoCapacity = cargoCapacity,
		MaxIntegrity = maxIntegrity,
		IsMobile = isMobile,
		StatusNote = statusNote,
	}
end

return table.freeze(UnitStatsCalculator)