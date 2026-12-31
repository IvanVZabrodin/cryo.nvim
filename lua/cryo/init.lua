-- What a config, and the modules in it, use to talk to the package manager.
-- See `:help cryo`.
local M = {}

local loader = require("cryo.loader")

---Requires the module the options are in
---@param name string
---@return Cryo.Config
local function read(name)
	local ok, opts = pcall(require, name)
	if ok and type(opts) == "table" then
		return opts
	end
	local why = ok and "it has to return a table" or tostring(opts)
	loader.unread = name .. " could not be read, so what it uses isn't known"
	vim.notify(("failed to load %s: %s"):format(name, why), vim.log.levels.ERROR)
	return {}
end

---Installs what's missing, and loads the modules. To be called once, from init.lua.
---@param config string | Cryo.Config the options, or the name of a Lua module that returns them
function M.setup(config)
	vim.validate("config", config, { "string", "table" })
	-- where the options are written, for the UI to go there
	local origin ---@type Cryo.OptionSource
	if type(config) == "string" then
		origin = { by = config:match("[^.]+$") .. ".lua", file = config }
		config = read(config)
	else
		local caller = debug.getinfo(2, "S")
		local file = caller and caller.source:match("^@(.+)$")
		origin = { by = file and vim.fs.basename(file) or "the config", file = file }
	end

	-- these have to be there before the first module is found or installed
	require("cryo.log").start()
	require("cryo.build").watch()

	loader.discover(config.modules or {}, origin)
	require("cryo.bisect").apply()
	loader.setup(config)
end

---Loads modules now, along with what they need
---@param names string | string[] names or paths
function M.load(names) loader.start(type(names) == "table" and names or { names }) end

---Whether a module has been loaded
---@param name string name or path
---@return boolean
function M.is_loaded(name) return loader.is_loaded(name) end

return M
