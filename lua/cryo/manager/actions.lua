-- What can be done to a module, shared by the views listing them
local M = {}

local locate = require("cryo.manager.locate")

---@param app Cryo.Manager
---@param m Cryo.LoadedModule?
function M.load(app, m)
	if not m then
		return
	end
	if m.loaded then
		return app:notify(m.name .. " is already loaded")
	elseif not m.enabled then
		return app:notify(
			m.name .. (m.error and " can't be loaded until its error is fixed" or " is turned off"),
			vim.log.levels.WARN
		)
	end
	app:load({ m.path })
end

---@param app Cryo.Manager
---@param m Cryo.LoadedModule?
function M.open(app, m)
	if m then
		app:jump(locate.module(m))
	end
end

---The keys that work on whichever module `get` returns
---@param app Cryo.Manager
---@param get fun(): Cryo.LoadedModule?
---@return Cryo.ViewKey[]
function M.keys(app, get)
	return {
		{ "l", function() M.load(app, get()) end, desc = "load" },
		{ "o", function() M.open(app, get()) end, desc = "open spec" },
	}
end

return M
