-- Another module that was loaded. There's nothing to arm, as the loader knows
-- best when that is.
local M = {}

local spec = require("cryo.spec")

---@param path string
---@return string
function M.id(path) return "after " .. path end

---@param value any name or path
---@param ctx Cryo.TriggerContext
---@return Cryo.Trigger[]?
function M.parse(value, ctx)
	if type(value) ~= "string" or value == "" then
		return nil
	end
	return { { kind = "module", id = M.id(spec.resolve(value, ctx.names)) } }
end

return M
