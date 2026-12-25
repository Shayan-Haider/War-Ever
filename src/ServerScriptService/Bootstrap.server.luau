--!strict
-- src/ServerScriptService/Bootstrap.server.luau
-- Idempotent server-side folder and remote bootstrapper for War-Ever (Prototype 0.5).
-- Creates all runtime containers and remotes synchronously on frame 0.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local WORKSPACE_FOLDER_NAMES: { string } = {
	"KingdomWorld",
	"ResourceNodes",
	"PlayerStructures",
	"ActiveUnits",
	"Assemblies",
}

local REMOTE_EVENT_NAMES: { string } = {
	"EconomyUpdated",
	"ToastNotification",
	"OpenWorkshopUI",
	"AssemblyUpdated",
	"BlueprintsUpdated",
	"UnitsUpdated",
}

local REMOTE_FUNCTION_NAMES: { string } = {
	"GetEconomySnapshot",
	"ProcessRecipe",
	"EquipTool",
	"PlacePart",
	"DemolishPart",
	"SaveBlueprint",
	"ListBlueprints",
	"DeleteBlueprint",
	"StampBlueprint",
	"DeployUnit",
	"RecallUnit",
	"CommandUnitMove",
	"TransferUnitCargo",
	"ListUnits",
}

local function ensureFolder(parent: Instance, folderName: string): Folder
	local existing: Instance? = parent:FindFirstChild(folderName)
	if existing ~= nil then
		if existing:IsA("Folder") then
			return existing
		end
		error(
			`[War-Ever][Bootstrap] Expected Folder '{folderName}' under {parent:GetFullName()}, found {existing.ClassName}`
		)
	end

	local folder = Instance.new("Folder")
	folder.Name = folderName
	folder.Parent = parent
	return folder
end

local function ensureRemoteEvent(parent: Instance, remoteName: string): RemoteEvent
	local existing: Instance? = parent:FindFirstChild(remoteName)
	if existing ~= nil then
		if existing:IsA("RemoteEvent") then
			return existing
		end
		error(
			`[War-Ever][Bootstrap] Expected RemoteEvent '{remoteName}' under {parent:GetFullName()}, found {existing.ClassName}`
		)
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = remoteName
	remote.Parent = parent
	return remote
end

local function ensureRemoteFunction(parent: Instance, remoteName: string): RemoteFunction
	local existing: Instance? = parent:FindFirstChild(remoteName)
	if existing ~= nil then
		if existing:IsA("RemoteFunction") then
			return existing
		end
		error(
			`[War-Ever][Bootstrap] Expected RemoteFunction '{remoteName}' under {parent:GetFullName()}, found {existing.ClassName}`
		)
	end

	local remote = Instance.new("RemoteFunction")
	remote.Name = remoteName
	remote.Parent = parent
	return remote
end

local function ensureRemotesTree(): Folder
	local existing: Instance? = ReplicatedStorage:FindFirstChild("Remotes")
	local remotesFolder: Folder
	local needsParenting = false

	if existing ~= nil then
		if not existing:IsA("Folder") then
			error(
				`[War-Ever][Bootstrap] Expected Folder 'Remotes' under ReplicatedStorage, found {existing.ClassName}`
			)
		end
		remotesFolder = existing
	else
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "Remotes"
		needsParenting = true
	end

	for i = 1, #REMOTE_EVENT_NAMES do
		ensureRemoteEvent(remotesFolder, REMOTE_EVENT_NAMES[i])
	end

	for i = 1, #REMOTE_FUNCTION_NAMES do
		ensureRemoteFunction(remotesFolder, REMOTE_FUNCTION_NAMES[i])
	end

	if needsParenting then
		remotesFolder.Parent = ReplicatedStorage
	end

	return remotesFolder
end

ensureRemotesTree()

for i = 1, #WORKSPACE_FOLDER_NAMES do
	ensureFolder(Workspace, WORKSPACE_FOLDER_NAMES[i])
end

print("[War-Ever] Bootstrap 0.5 complete")