-- Loads modules, and keeps track of them
local M = {}

local Graph = require("cryo.graph")
local folder = require("cryo.dir")
local log = require("cryo.log")
local parse = require("cryo.parse")
local spec = require("cryo.spec")
local triggers = require("cryo.triggers")
local after_module = require("cryo.triggers.module")

---@type Cryo.Graph by path
M.graph = Graph.new()
---@type table<string, Cryo.LoadedModule> by path
M.modules = {}
---@type string[] paths of the modules that have to be installed
M.remotes = {}
---@type table<string, string> see `resolve`
M.names = {}
---the user's options, by module name
---@type Cryo.Config
M.options = {}
---where those are written
---@type Cryo.OptionSource
M.origin = { by = "the config" }
---what is waited for, and the paths of the modules that do, by the trigger's id
---@type table<string, { trigger: Cryo.Trigger, paths: string[] }>
M.events = {}
---when each event last loaded its modules
---@type table<string, integer>
M.fired = {}
---when startup began, all modules were known, plugins were there, and it ended,
---in nanoseconds
---@type { start: integer?, parsed: integer?, installed: integer?, finish: integer? }
M.timing = {}

---Lets the UI, or anything else, follow along through `User` autocommands
local function announce(pattern, data)
	vim.api.nvim_exec_autocmds("User", { pattern = pattern, data = data, modeline = false })
end

---set if the options couldn't be read
---@type string?
M.unread = nil

---Whether modules may be missing from `M.modules` because of an error, so that
---plugins only seem to be unused
---@return string? why
function M.incomplete()
	if M.unread then
		return M.unread
	end
	for _, m in pairs(M.modules) do
		-- only those that couldn't be read are both
		if m.error and not m.enabled then
			return ("%s could not be read, so what it uses isn't known"):format(m.name)
		end
	end
end

---@param name string a module's name or path
---@return string path
function M.resolve(name) return spec.resolve(name, M.names) end

---Finds out about all modules, without loading them
---@param specs Cryo.Specs
---@param origin Cryo.OptionSource? where they are written
function M.discover(specs, origin)
	M.timing.start = M.timing.start or vim.uv.hrtime()
	M.origin = origin or M.origin
	M.modules, M.remotes, M.names = parse.parse(specs, M.origin)

	M.graph = Graph.new()
	for path, m in pairs(M.modules) do
		M.graph:add_node(path, m.dependencies, m.dependors, m.priority)
	end
	M.graph:prebuild()

	for _, cycle in ipairs(M.graph.cycles) do
		vim.notify("circular dependency, load order may be wrong: " .. table.concat(cycle, " -> "), vim.log.levels.WARN)
	end
	M.timing.parsed = vim.uv.hrtime()
end

---@param m Cryo.LoadedModule
local function set_up(m)
	-- plugins may not expect their commands to exist already
	for _, trigger in ipairs(m.events) do
		local kind = triggers.kind(trigger.kind)
		if kind.disarm then
			kind.disarm(trigger)
		end
	end

	if m.dir or spec.is_remote(m.path) then
		local start = vim.uv.hrtime()
		if m.dir then
			local err = folder.add(m.dir)
			if err then
				error(err, 0)
			end
			folder.source(m.dir)
		else
			vim.cmd.packadd(spec.repo_name(m.path))
		end
		m.stats.packadd = vim.uv.hrtime() - start
	end

	-- a copy for those that may modify it, as this runs again if loading fails
	local given = m.opts
	if m.confmerge ~= parse.merge then
		local ok, copy = pcall(vim.deepcopy, given)
		given = ok and copy or given
	end
	local opts = m.confmerge(given, M.options[m.name] or {})
	-- a snapshot for the UI, as plugins may modify what they're given
	local copied, copy = pcall(vim.deepcopy, opts)
	m.final_opts = copied and copy or opts

	if m.setup == false then
		return
	elseif m.setup then
		m.setup(opts)
		return
	end

	local start = vim.uv.hrtime()
	local suc, mod, _, err = spec.attempt_load(m.modnames)
	m.stats.find = m.stats.find + vim.uv.hrtime() - start
	if suc and type(mod) == "table" and type(mod.setup) == "function" then
		mod.setup(opts)
		return
	end

	if err then
		error(err, 0)
	elseif m.only_nested then
		log.add("has no setup function, so it was only made available", m.path)
	else
		local why = suc and "it has no setup()"
			or "there is no Lua module called " .. table.concat(spec.list(m.modnames), " or ")
		local message = "%s was added, but %s. Set `setup = false` if there's nothing to set up"
			.. (suc and "." or ", or `modname` if it has another name.")
		vim.notify(message:format(m.name, why), vim.log.levels.WARN)
	end
end

---keeps the full path of each stack frame, which tracebacks shorten
---@return { message: string, trace: string, frames: { file: string, line: integer }[] }
local function capture(err)
	local frames = {}
	for level = 2, 40 do
		local info = debug.getinfo(level, "Sl")
		if not info then
			break
		end
		if vim.startswith(info.source, "@/") and info.currentline > 0 then
			table.insert(frames, { file = info.source:sub(2), line = info.currentline })
		end
	end
	local message = type(err) == "string" and err or vim.inspect(err)
	return { message = message, trace = debug.traceback(message, 2), frames = frames }
end

---@class Cryo.LoadReason
---@field kind "startup" | "event" | "dependency" | "module" | "build" | "manual"
---@field by string? the event, or the path of the module that needed it

---modules being loaded right now, as one can load others from its setup
---@type { path: string, inner: integer }[]
local loading = {}
local loaded_count = 0

---@param m Cryo.LoadedModule
---@return string? path of the module whose error keeps this one from working
local function blocked_by(m)
	-- not those that only list this one under `dependors`, as it may do without them
	for _, path in ipairs(m.dependencies) do
		local dep = M.modules[path]
		if dep and not dep.loaded and (dep.error or dep.blocked) then
			return dep.blocked or path
		end
	end
end

---Starts waiting for a trigger, if that would load anything
---@param trigger Cryo.Trigger
---@param paths string[]
local function arm(trigger, paths)
	local kind = triggers.kind(trigger.kind)
	if kind.arm and vim.iter(paths):any(function(path) return M.modules[path].enabled end) then
		kind.arm(trigger, function() return select(2, M.emit(trigger.id)) end, paths)
	end
end

---Lets the commands and keys of a module that failed be used to try again
---@param m Cryo.LoadedModule
local function rearm(m)
	for _, trigger in ipairs(m.events) do
		local kind, waiting = triggers.kind(trigger.kind), M.events[trigger.id]
		if waiting and kind.is_free and kind.is_free(trigger) then
			arm(trigger, waiting.paths)
		end
	end
end

---@param m Cryo.LoadedModule
---@return boolean
local function is_installed(m) return vim.uv.fs_stat(spec.install_dir(spec.repo_name(m.path))) ~= nil end

---loads a module, reporting any error so that the other modules still load
---@param m Cryo.LoadedModule
---@param reason Cryo.LoadReason
---@return string? problem why the module was not loaded
local function load_module(m, reason)
	if m.enabled ~= true then
		return "not enabled"
	elseif m.loaded == true then
		return "already loaded"
	end

	m.error = m.clash and m.error or nil
	m.reason = reason
	m.blocked = blocked_by(m)
	if m.blocked then
		local by = M.modules[m.blocked].name
		log.add(("not loaded, as %s failed"):format(by), m.path, vim.log.levels.WARN)
		announce("CryoLoad", { path = m.path, name = m.name, blocked = m.blocked })
		return "blocked by " .. by
	end

	if m.clash or m.missing and not is_installed(m) then
		m.error = m.error or "it isn't installed"
		log.add("not loaded, as " .. m.error, m.path, vim.log.levels.ERROR)
		if M.timing.finish then -- at startup, this was already reported
			vim.notify(("%s can't be loaded, as %s"):format(m.name, m.error), vim.log.levels.ERROR)
		end
		announce("CryoLoad", { path = m.path, name = m.name, error = m.error })
		return m.clash and "same folder as " .. m.clash or "not installed"
	end

	m.loaded = true
	m.stats.packadd = 0
	loaded_count = loaded_count + 1
	m.order = loaded_count
	m.at_startup = M.timing.finish == nil
	announce("CryoLoadPre", { path = m.path, name = m.name })

	local entry = { path = m.path, inner = 0 }
	local found = m.stats.find
	table.insert(loading, entry)
	local start = vim.uv.hrtime()
	local suc, res = xpcall(set_up, capture, m)
	local total = vim.uv.hrtime() - start
	table.remove(loading)
	if loading[#loading] then
		loading[#loading].inner = loading[#loading].inner + total
	end
	-- when it began, and how long it took with everything it loaded
	m.began = start - (M.timing.start or start)
	m.took = total
	-- its own time, without that of modules it loaded
	m.stats.setup = math.max(0, total - entry.inner - m.stats.packadd - (m.stats.find - found))

	if suc then
		log.add(("loaded in %.1fms"):format((total - entry.inner) / 1e6), m.path)
	else
		-- allows a retry with `:Cryo load`
		m.loaded = false
		m.error = res.message
		rearm(m)
		log.add(res.message, m.path, vim.log.levels.ERROR, res)
		vim.notify("error while loading module " .. m.name .. ":\n" .. res.trace, vim.log.levels.ERROR)
	end
	announce("CryoLoad", { path = m.path, name = m.name, error = m.error })
	local after = after_module.id(m.path)
	if suc and M.events[after] then
		M.emit(after)
	end
	return not suc and "error" or nil
end

---the modules that starting these would load, in order
---@param mods string[] names or paths
---@return Cryo.LoadedModule[]
function M.preview(mods)
	local paths = {}
	for _, name in ipairs(mods) do
		local path = M.resolve(name)
		if M.modules[path] then
			table.insert(paths, path)
		end
	end
	local res = {}
	for _, path in ipairs(M.graph:filter(paths)) do
		local m = M.modules[path]
		if m and m.enabled and not m.loaded then
			table.insert(res, m)
		end
	end
	return res
end

---Loads modules, after everything they need
---@param mods string[] names or paths
---@param reason Cryo.LoadReason?
---@return string[] problems a line for each module that wasn't loaded
function M.start(mods, reason)
	local paths, direct = {}, {}
	for _, name in ipairs(mods) do
		local path = M.resolve(name)
		if M.graph.nodes[path] then
			direct[path] = true
			table.insert(paths, path)
		else
			vim.notify("unknown module " .. name, vim.log.levels.WARN)
		end
	end

	if not reason then
		local by = loading[#loading]
		reason = by and { kind = "module", by = by.path } or { kind = "manual" }
	end

	local order = M.graph:filter(paths)
	local included = {}
	for _, path in ipairs(order) do
		included[path] = true
		local m = M.modules[path]
		-- everything gets another try
		if m and m.enabled and not m.loaded then
			m.error, m.blocked = nil, nil
		end
	end

	local problems = {}
	for _, path in ipairs(order) do
		local m = M.modules[path]
		local why = reason
		if not direct[path] then
			local needed_by = vim.tbl_filter(
				function(dor) return included[dor] end,
				vim.tbl_keys(M.graph.nodes[path].dors)
			)
			table.sort(needed_by)
			why = { kind = "dependency", by = needed_by[1] }
		end
		local problem = m and load_module(m, why)
		if problem and (direct[path] or not m.loaded) then
			table.insert(problems, m.name .. ": " .. problem)
		end
	end

	-- what was waiting for one of these to be fixed
	for path, m in pairs(M.modules) do
		local by = m.blocked
		if by and M.modules[by].loaded then
			M.start({ path }, { kind = "module", by = by })
		end
	end

	return problems
end

---loads the modules waiting on an event, without the event happening
---@param id string of a trigger
---@return integer count of the modules this was about
---@return string[] problems a line for each module that wasn't loaded
function M.emit(id)
	M.fired[id] = os.time()
	local waiting = M.events[id] and M.events[id].paths or {}
	local count = #M.preview(waiting)
	return count, M.start(waiting, { kind = "event", by = id })
end

---Whether a module has been loaded
---@param name string a module's name or path
---@return boolean
function M.is_loaded(name)
	local m = M.modules[M.resolve(name)]
	return m ~= nil and m.loaded
end

---Installs what's missing, then loads the startup modules and registers the rest
---@param opts Cryo.Config
function M.setup(opts)
	M.options = opts
	local named = { cryo = true }
	for _, m in pairs(M.modules) do
		named[m.name] = true
	end
	for name in pairs(named) do
		if opts[name] ~= nil and type(opts[name]) ~= "table" then
			local message = "the options for `%s` have to be a table, not a %s, so they're ignored"
			vim.notify(message:format(name, type(opts[name])), vim.log.levels.ERROR)
			opts[name] = nil
		end
	end
	local build = require("cryo.build")
	if #M.remotes > 0 then
		local packs = vim.tbl_map(function(path) return spec.pack_spec(path, M.modules[path].version) end, M.remotes)
		local view = require("cryo.startup").open(packs, opts.cryo)
		-- a failed download shouldn't stop the modules that are installed
		local suc, err = pcall(vim.pack.add, packs, { load = function() end })
		if not suc then
			local missing = {}
			for _, path in ipairs(M.remotes) do
				local m = M.modules[path]
				m.missing = not is_installed(m)
				table.insert(missing, m.missing and m.name or nil)
			end
			table.sort(missing)
			err = tostring(err)
			if #missing > 0 then
				err = ("%s\n\nNot installed: %s. Restart to try again."):format(err, table.concat(missing, ", "))
			end
			log.add(err, nil, vim.log.levels.ERROR)
			vim.notify(err, vim.log.levels.ERROR)
		end
		build.before_load(view and view.building)
		if view then
			view.installed()
		end
	else
		build.before_load()
	end
	M.timing.installed = vim.uv.hrtime()

	local startup = {}
	M.events = {}
	for path, m in pairs(M.modules) do
		if m.lazy == false then
			table.insert(startup, path)
		else
			for _, trigger in ipairs(m.events) do
				M.events[trigger.id] = M.events[trigger.id] or { trigger = trigger, paths = {} }
				table.insert(M.events[trigger.id].paths, path)
			end
		end
	end
	for _, waiting in pairs(M.events) do
		arm(waiting.trigger, waiting.paths)
	end

	M.start(startup, { kind = "startup" })
	require("cryo.command").setup()

	M.timing.finish = vim.uv.hrtime()
	announce("CryoStarted", {})
	build.after_load()
	vim.api.nvim_create_autocmd("UIEnter", {
		once = true,
		callback = vim.schedule_wrap(function() require("cryo.history").record() end),
	})
end

return M
