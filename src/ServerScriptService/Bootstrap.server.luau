--!strict
-- src/ServerScriptService/Bootstrap.server.luau
-- Idempotent server-side folder bootstrapper for War-Ever (Prototype 0.1).
-- Creates runtime containers synchronously on frame 0 before world generation runs.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local WORKSPACE_FOLDER_NAMES: { string } = {
	"KingdomWorld",
	"ResourceNodes",
	"PlayerStructures",
	"ActiveUnits",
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

ensureFolder(ReplicatedStorage, "Remotes")

for i = 1, #WORKSPACE_FOLDER_NAMES do
	ensureFolder(Workspace, WORKSPACE_FOLDER_NAMES[i])
end

print("[War-Ever] Bootstrap 0.1 complete")