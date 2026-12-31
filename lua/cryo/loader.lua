-- Loads modules, and keeps track of them
local M = {}

local Graph = require("cryo.graph")
local log = require("cryo.log")
local parse = require("cryo.parse")
local replay = require("cryo.replay")
local spec = require("cryo.spec")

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
---@type table<string, string[]> paths of the modules waiting for each event, as written by `parse`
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

---commands that only exist to load the modules that make the real ones
---@type table<string, boolean>
local stubs = {}

---@param name string
local function remove_stub(name)
	if stubs[name] then
		stubs[name] = nil
		pcall(vim.api.nvim_del_user_command, name)
	end
end

---@param m Cryo.LoadedModule
local function set_up(m)
	-- plugins may not expect their commands to exist already
	for _, event in ipairs(m.events) do
		if vim.startswith(event, ":") then
			remove_stub(event:sub(2))
		end
	end

	if spec.is_remote(m.path) then
		local start = vim.uv.hrtime()
		vim.cmd.packadd(spec.repo_name(m.path))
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

	m.error = nil
	m.reason = reason
	m.blocked = blocked_by(m)
	if m.blocked then
		local by = M.modules[m.blocked].name
		log.add(("not loaded, as %s failed"):format(by), m.path, vim.log.levels.WARN)
		announce("CryoLoad", { path = m.path, name = m.name, blocked = m.blocked })
		return "blocked by " .. by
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
		log.add(res.message, m.path, vim.log.levels.ERROR, res)
		vim.notify("error while loading module " .. m.name .. ":\n" .. res.trace, vim.log.levels.ERROR)
	end
	announce("CryoLoad", { path = m.path, name = m.name, error = m.error })
	if suc and M.events["after " .. m.path] then
		M.emit("after " .. m.path)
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

---Makes a command that loads the modules, and then runs the real command
---@param name string
---@param mods string[]
local function register_command(name, mods)
	local event = ":" .. name
	local function load()
		remove_stub(name)
		M.fired[event] = os.time()
		M.start(mods, { kind = "event", by = event })
	end

	stubs[name] = true
	vim.api.nvim_create_user_command(name, function(args)
		load()
		local info = vim.api.nvim_buf_get_commands(0, {})[name] or vim.api.nvim_get_commands({})[name]
		if not info then
			vim.notify(
				("%s was loaded, but has no command :%s"):format(table.concat(mods, ", "), name),
				vim.log.levels.ERROR
			)
			return
		end

		-- where this is a second command or a comment, it was taken for an argument
		if info.bar and args.args:find('[|"]') then
			local range = args.range == 2 and args.line1 .. "," .. args.line2
				or args.range == 1 and tostring(args.line1)
				or ""
			vim.cmd(("%s %s%s%s %s"):format(args.mods, range, name, args.bang and "!" or "", args.args))
			return
		end

		local cmd = { cmd = name, bang = args.bang, mods = args.smods, args = args.fargs }
		if args.range == 1 then
			cmd.range = { args.line1 }
		elseif args.range == 2 then
			cmd.range = { args.line1, args.line2 }
		elseif args.count >= 0 then
			cmd.count = args.count
		end
		-- these take everything as a single argument, spaces included
		if args.args ~= "" and info.nargs:find("[1?]") then
			cmd.args = { args.args }
		end
		vim.cmd(cmd)
	end, {
		bang = true,
		range = true,
		nargs = "*",
		complete = function(_, line)
			load()
			return vim.fn.getcompletion(line, "cmdline")
		end,
	})
end

---Loads the modules once the event happens
---@param event string see `normalize_event` in spec.lua
---@param mods string[] paths
local function register_event(event, mods)
	if vim.startswith(event, "after ") then
		return -- `load_module` takes care of these
	elseif vim.startswith(event, ":") then
		if vim.iter(mods):any(function(path) return M.modules[path].enabled end) then
			register_command(event:sub(2), mods)
		end
		return
	end

	local name, pattern = event:match("^(%S+)%s+(.+)$")
	vim.api.nvim_create_autocmd(name or event, {
		pattern = pattern,
		once = true,
		callback = function(ev)
			M.fired[event] = os.time()
			local before = replay.snapshot(ev.event)
			M.start(mods, { kind = "event", by = event })
			replay.run(ev, before)
		end,
	})
end

---loads the modules waiting on an event, without the event happening
---@param event string
---@return integer count
function M.emit(event)
	M.fired[event] = os.time()
	local waiting = M.events[event] or {}
	local count = #M.preview(waiting)
	M.start(waiting, { kind = "event", by = event })
	return count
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
	local build = require("cryo.build")
	if #M.remotes > 0 then
		local packs = vim.tbl_map(function(path) return spec.pack_spec(path, M.modules[path].version) end, M.remotes)
		local view = require("cryo.startup").open(packs, opts.cryo)
		-- a failed download shouldn't stop the modules that are installed
		local suc, err = pcall(vim.pack.add, packs, { load = function() end })
		if not suc then
			log.add(tostring(err), nil, vim.log.levels.ERROR)
			vim.notify(tostring(err), vim.log.levels.ERROR)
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
			for _, event in ipairs(m.events) do
				M.events[event] = M.events[event] or {}
				table.insert(M.events[event], path)
			end
		end
	end
	for event, paths in pairs(M.events) do
		register_event(event, paths)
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
