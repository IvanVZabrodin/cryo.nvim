-- What the views need to know about modules
local M = {}

local loader = require("cryo.loader")

---@alias Cryo.ModuleState "loaded" | "waiting" | "failed" | "blocked" | "disabled"

M.STATES = { "loaded", "waiting", "failed", "blocked", "disabled" }

M.ICONS = {
	loaded = { "●", "CryoUIOk" },
	waiting = { "○", "CryoUIMuted" },
	failed = { "✗", "CryoUIError" },
	blocked = { "⊗", "CryoUIWarn" },
	disabled = { "⊘", "CryoUIWarn" },
}

---@return Cryo.ModuleState
function M.state(m)
	return m.error and "failed"
		or not m.enabled and "disabled"
		or m.loaded and "loaded"
		or m.blocked and "blocked"
		or "waiting"
end

---@return Cryo.UI.Span
function M.icon(m) return vim.list_slice(M.ICONS[M.state(m)]) end

---@return Cryo.LoadedModule[] sorted by name
function M.modules()
	local res = vim.tbl_values(loader.modules)
	table.sort(res, function(a, b) return a.name:lower() < b.name:lower() end)
	return res
end

---@param path string
---@return string
function M.name(path)
	local m = loader.modules[path]
	return m and m.name or path
end

---Milliseconds spent on this module alone, or nil if it wasn't loaded
function M.time(m) return m.loaded and (m.stats.find + m.stats.packadd + m.stats.setup) / 1e6 or nil end

---@param ms number
function M.ms(ms) return ("%.1fms"):format(ms) end

local function sorted(set)
	local res = vim.tbl_filter(function(path) return loader.modules[path] ~= nil end, vim.tbl_keys(set))
	table.sort(res, function(a, b) return M.name(a):lower() < M.name(b):lower() end)
	return res
end

---@return string[] paths
function M.needs(path) return sorted((loader.graph.nodes[path] or { deps = {} }).deps) end

---@return string[] paths
function M.needed_by(path) return sorted((loader.graph.nodes[path] or { dors = {} }).dors) end

---Why a module was loaded, or what would load it
---@return Cryo.UI.Line
function M.why(m)
	local state = M.state(m)
	local reason = m.reason
	if state == "disabled" then
		return { { "turned off" .. (m.excluded and " by " .. m.excluded or ""), "CryoUIMuted" } }
	elseif state == "blocked" then
		return { { "blocked by ", "CryoUIMuted" }, { M.name(m.blocked), "CryoUIError" } }
	elseif reason and (state == "loaded" or state == "failed") then
		if reason.kind == "startup" then
			return { { "startup", "CryoUIMuted" } }
		elseif reason.kind == "event" then
			return { { "event ", "CryoUIMuted" }, { reason.by } }
		elseif reason.kind == "dependency" then
			return { { "needed by ", "CryoUIMuted" }, { M.name(reason.by) } }
		elseif reason.kind == "module" then
			return { { "loaded by ", "CryoUIMuted" }, { M.name(reason.by) } }
		elseif reason.kind == "build" then
			return { { "to build it", "CryoUIMuted" } }
		end
		return { { "by hand", "CryoUIMuted" } }
	elseif state == "failed" then
		return { { "module not found or broken", "CryoUIError" } }
	elseif next(m.events) then
		return { { "waits for ", "CryoUIMuted" }, { M.events(m) } }
	end
	return { { "only when needed", "CryoUIMuted" } }
end

---What a module waits for, to be shown
---@return string
function M.events(m)
	return table.concat(M.unique(vim.tbl_map(function(trigger) return trigger.id end, m.events)), ", ")
end

---@param list string[]
function M.unique(list)
	local seen, res = {}, {}
	for _, v in ipairs(list) do
		if not seen[v] then
			seen[v] = true
			table.insert(res, v)
		end
	end
	return res
end

---The options a module got, or would get now
---@return table
function M.final_options(m)
	if m.final_opts then
		return m.final_opts
	end
	-- on copies, as confmerge may modify what it's given
	local ok, opts = pcall(
		function() return m.confmerge(vim.deepcopy(m.opts), vim.deepcopy(loader.options[m.name] or {})) end
	)
	return ok and opts or m.opts
end

---Everything that contributed options, in order of increasing importance
---@return Cryo.OptionSource[]
function M.sources(m)
	local res = vim.list_slice(m.sources)
	if loader.options[m.name] then
		local origin = loader.origin
		table.insert(res, { by = origin.by, file = origin.file, top = true, opts = loader.options[m.name] })
	end
	return res
end

local function get(t, keys, count)
	for i = 1, count or #keys do
		if type(t) ~= "table" then
			return nil
		end
		t = t[keys[i]]
	end
	return t
end

---@param m Cryo.LoadedModule
---@param keys string[]
---@return Cryo.OptionSource[] sources that gave this value: the last one, or all if they were combined
function M.origin(m, keys)
	local sources = M.sources(m)
	-- a confmerge can expand values, so fall back to where the parent came from
	for count = #keys, 1, -1 do
		local found = {}
		for _, source in ipairs(sources) do
			local value = get(source.opts, keys, count)
			if value ~= nil and (count == #keys or type(value) ~= "table") then
				table.insert(found, source)
			end
		end
		if #found > 0 then
			local custom = loader.modules[m.path] and M.has_confmerge(m)
			local combined = custom and vim.islist(get(M.final_options(m), keys))
			return combined and found or { found[#found] }
		end
	end
	return {}
end

---@return boolean
function M.has_confmerge(m)
	local module = m.module and package.loaded[m.module]
	return type(module) == "table" and module.confmerge ~= nil
end

---@param sources Cryo.OptionSource[]
---@return string
function M.origin_text(sources)
	local names = vim.tbl_map(function(source) return M.name(source.by) end, sources)
	return #names > 0 and table.concat(M.unique(names), " + ") or "computed"
end

---@class Cryo.OptionRow
---@field m Cryo.LoadedModule
---@field keys string[]
---@field value any

---Every option of a module, with nested tables flattened
---@return Cryo.OptionRow[]
function M.options(m)
	local res = {}
	local function add(value, keys)
		local nested = type(value) == "table" and next(value) ~= nil and #keys < 8 and getmetatable(value) == nil
		if nested then
			for k in pairs(value) do
				nested = nested and type(k) == "string"
			end
		end
		if nested or #keys == 0 then
			local names = vim.tbl_filter(function(k) return type(k) == "string" end, vim.tbl_keys(value))
			table.sort(names)
			for _, k in ipairs(names) do
				add(value[k], vim.list_extend(vim.list_slice(keys), { k }))
			end
		else
			table.insert(res, { m = m, keys = keys, value = value })
		end
	end
	add(M.final_options(m), {})
	return res
end

---@param value any
---@return string
function M.inspect(value)
	if type(value) == "function" then
		return "function"
	end
	return (vim.inspect(value, { newline = " ", indent = "" }):gsub("<function %d+>", "function"))
end

---What the time of a module is made of
M.PARTS = {
	{ "find", "CryoUIBar1", "finding its code" },
	{ "packadd", "CryoUIBar2", "packadd" },
	{ "setup", "CryoUIBar3", "setup" },
}

---@param name string a Lua module, or already the path of a file
---@return string? path
function M.module_file(name)
	if vim.fn.isabsolutepath(name) == 1 then
		return name
	end
	local found = vim.loader.find(name)[1]
	return found and found.modpath
end

return M
