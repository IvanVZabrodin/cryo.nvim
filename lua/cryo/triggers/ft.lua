-- A filetype
local M = {}

local event = require("cryo.triggers.event")

---@param value any
---@return Cryo.Trigger[]?
function M.parse(value)
	if type(value) ~= "string" or value == "" then
		return nil
	end
	return { { kind = "ft", id = "FileType " .. value, event = "FileType", pattern = value } }
end

M.arm = event.arm
M.simulate = event.simulate

return M
