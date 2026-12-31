-- Merges all module specs, from the config and from the modules themselves, into
-- one flat table of modules
local M = {}

local folder = require("cryo.dir")
local log = require("cryo.log")
local spec_of = require("cryo.spec")
local triggers = require("cryo.triggers")

---How options are merged, unless a module has its own `confmerge`
function M.merge(a, b) return vim.tbl_deep_extend("force", a, b) end
local merge = M.merge

---@param path string
---@param spec Cryo.Spec | Cryo.Module
local function clean(path, spec)
	for _, problem in ipairs(spec_of.clean(spec)) do
		vim.notify(("%s: %s, so it's ignored"):format(path, problem), vim.log.levels.ERROR)
	end
end

---The field for what used to be written in `events`, as `{ kind, value }`
local MOVED = { ft = "ft", cmd = "cmd", onload = "after", aucmd = "events" }

---Says how to write what a module can't wait for
---@param m Cryo.LoadedModule
---@param invalid { field: string, value: any }[]
---@param ctx Cryo.TriggerContext
local function report_events(m, invalid, ctx)
	local function show(value) return vim.inspect(value, { newline = " ", indent = "" }) end
	local lines, commands = {}, {}
	for _, event in ipairs(invalid) do
		local value = event.value
		if event.field == "events" then
			local name = type(value) == "table" and value[1] or value
			local field = type(value) == "table" and value[2] ~= nil and MOVED[name]
			if type(value) == "string" and ctx.modules[spec_of.resolve(value, ctx.names)] then
				field = "after"
			end
			if field then
				local new = type(value) == "table" and value[2] or value
				table.insert(lines, ("`%s` isn't an event, write `%s = %s`"):format(show(value), field, show(new)))
				goto continue
			end
			local first = type(name) == "string" and name:match("^%S+")
			local meant = first
				and vim.fn.exists("##" .. first) == 0
				and require("cryo.similar")(first, vim.fn.getcompletion("", "event"))
			if meant then
				table.insert(lines, ("there is no event `%s`, did you mean `%s`?"):format(first, meant))
				goto continue
			elseif type(value) == "string" and value:find("^%u%w*$") then
				table.insert(commands, value)
				goto continue
			end
		end
		table.insert(lines, ("invalid `%s`: %s"):format(event.field, vim.inspect(value)))
		::continue::
	end
	if #commands > 0 then
		table.sort(commands)
		local field = show(#commands == 1 and commands[1] or commands)
		table.insert(lines, ("`events` has no such events. If these are commands, write `cmd = %s`"):format(field))
	end
	if #lines > 0 then
		vim.notify(m.name .. ": " .. table.concat(lines, "\n"), vim.log.levels.WARN)
	end
end

---Says which modules a module waits for in vain
---@param m Cryo.LoadedModule
---@param names table<string, string>
local function report_unknown(m, names)
	for _, trigger in ipairs(m.events) do
		if trigger.unknown then
			local others = vim.tbl_filter(function(name) return names[name] ~= m.path end, vim.tbl_keys(names))
			local meant = require("cryo.similar")(trigger.unknown, others)
			m.waits_in_vain = ("it waits for `%s`, but there's no such module%s"):format(
				trigger.unknown,
				meant and (", did you mean `%s`?"):format(meant) or ""
			)
			vim.notify(("%s: %s"):format(m.name, m.waits_in_vain), vim.log.levels.WARN)
		end
	end
end

---Leaves out plugins that would be installed in the folder of another one
---@param modules table<string, Cryo.LoadedModule>
---@param remotes string[] paths
---@return string[] paths
local function without_clashes(modules, remotes)
	-- one that's already in use comes first, then those the user asked for themselves
	local function rank(path) return modules[path].module and 1 or modules[path].only_nested and 3 or 2 end
	table.sort(remotes, function(a, b)
		if rank(a) ~= rank(b) then
			return rank(a) < rank(b)
		end
		return a < b
	end)
	local by_name, res = {}, {}
	for _, path in ipairs(remotes) do
		local name = spec_of.repo_name(path)
		if by_name[name] then
			local m = modules[path]
			m.clash = by_name[name]
			m.error = ("its folder would be `%s`, like that of %s"):format(name, m.clash)
			vim.notify(("%s can't be used, as %s"):format(path, m.error), vim.log.levels.ERROR)
		else
			by_name[name] = path
			table.insert(res, path)
		end
	end
	return res
end

---@class Cryo.Hint
---@field cryo boolean?
---@field modnames string?
---@field disabled boolean?
---@field pin boolean?
---@field dir string?
---@field version table<string, any>
---@field conflicts string[] what is wrong with the version

---@param hint Cryo.Hint
---@param spec Cryo.Spec
local function add_hint(hint, spec)
	if hint.cryo == nil then
		hint.cryo = spec.cryo
	end
	hint.modnames = hint.modnames or spec.modname
	hint.pin = hint.pin or spec.pin
	hint.dir = hint.dir or spec_of.dir(spec)
	hint.disabled = hint.disabled or not spec_of.is_enabled(spec)
	for _, field in ipairs(spec_of.VERSION_FIELDS) do
		local value = spec[field]
		if value == nil and field == "branch" and type(spec.path) == "table" then
			value = spec.path.branch
		end
		local before = hint.version[field]
		if value ~= nil and before ~= nil and tostring(before) ~= tostring(value) then
			table.insert(hint.conflicts, ("two values for `%s`: %s and %s"):format(field, before, value))
		elseif value ~= nil then
			hint.version[field] = value
		end
	end
end

---A module may be mentioned in several places, so its spec is put together in steps:
---
--- 1. `collect_names` finds the paths and names of all modules, following nested
---    specs, but `dependors` only once the module turns out to be there.
---    `require_all` requires those that are cryo modules, as they can have
---    specs of their own, and repeats this until nothing new turns up.
--- 2. `register` merges every mention of a module in a spec.
--- 3. `register_cryomod` adds what cryo modules say about themselves.
--- 4. `finish` replaces names with paths, and fills in what's still undecided.
---@param specs Cryo.Specs
---@param origin Cryo.OptionSource? where `specs` are written
---@return table<string, Cryo.LoadedModule> modules by path
---@return string[] remotes paths of the modules that have to be installed
---@return table<string, string> names to be used with `resolve`
function M.parse(specs, origin)
	origin = origin or { by = "the config" }
	specs = spec_of.list(specs)
	local modules = {} ---@type table<string, Cryo.LoadedModule>
	---what's only needed until `finish`, by path
	local drafts = {} ---@type table<string, { named: boolean, dependencies: Cryo.Specs, dependors: Cryo.Specs, submodules: Cryo.Specs, events: { field: string, value: any }[] }>
	local names = {} ---@type table<string, string> names to paths, or to other names
	local mentioned = {} ---@type table<string, string> like names, without those that were derived from a path
	---every mention of a module, by its path or name, whichever was written
	local hints = {} ---@type table<string, Cryo.Spec[]>
	local merged_hints ---@type table<string, Cryo.Hint>?

	---What's needed to require or install modules, which has to be known before anything else
	---@return table<string, Cryo.Hint> by path
	local function hints_by_path()
		if not merged_hints then
			merged_hints = {}
			for written, mentions in pairs(hints) do
				local path = spec_of.resolve(written, names)
				merged_hints[path] = merged_hints[path] or { version = {}, conflicts = {} }
				for _, spec in ipairs(mentions) do
					add_hint(merged_hints[path], spec)
				end
			end
		end
		return merged_hints
	end

	---the cryo modules, by path, or false for those that couldn't be required
	local cryomods = {} ---@type table<string, { name: string, mod: Cryo.Module } | false>
	local errors = {} ---@type table<string, string> why they couldn't be, by path
	local times = {} ---@type table<string, integer> how long requiring them took, by path

	---`dependors`, which only say something about modules that are also mentioned elsewhere
	local dependors = {} ---@type { name: string | number, spec: Cryo.Spec | string }[]

	local collect_names

	local function collect_nested(spec)
		collect_names(spec_of.list(spec.dependencies))
		collect_names(spec_of.list(spec.submodules))
		for name, dependor in pairs(spec_of.list(spec.dependors)) do
			table.insert(dependors, { name = name, spec = dependor })
		end
	end

	function collect_names(list)
		for name, spec in pairs(list) do
			spec = spec_of.normalize(spec)
			local path = spec_of.path(spec)
			if not path then
				vim.notify("missing path for module: " .. vim.inspect(spec), vim.log.levels.ERROR)
				goto continue
			end
			clean(path, spec)

			if type(name) == "string" then
				names[name] = path
				mentioned[name] = path
				-- if this was taken for a path before, it's now known to be a name
				cryomods[name] = cryomods[name] or nil
			end
			if spec_of.simple_name(path) ~= path then
				names[spec_of.simple_name(path)] = path
			end
			mentioned[path] = path

			hints[path] = hints[path] or {}
			table.insert(hints[path], spec)
			merged_hints = nil

			if spec_of.is_enabled(spec) then
				collect_nested(spec)
			end
			::continue::
		end
	end

	local tried = {}
	local function require_cryomod(name)
		local path = spec_of.resolve(name, names)
		if tried[path] then
			return
		end
		tried[path] = true

		local hint = hints_by_path()[path] or { version = {} }
		local remote = hint.dir ~= nil or spec_of.is_remote(path)
		if hint.disabled or hint.cryo == false or (remote and hint.cryo ~= true) then
			return
		end

		local modnames = hint.modnames or (remote and spec_of.likely_modnames(path) or path)
		if hint.dir then
			local why = folder.add(hint.dir)
			if why then
				cryomods[path] = false
				errors[path] = why
				return
			end
		elseif remote then
			local version = spec_of.version(hint.version)
			local added, why = pcall(vim.pack.add, { spec_of.pack_spec(path, version) }, { load = false })
			if not added then
				cryomods[path] = false
				errors[path] = tostring(why)
				return
			end
		end

		local start = vim.uv.hrtime()
		local ok, mod, found, err = spec_of.attempt_load(modnames)
		times[path] = vim.uv.hrtime() - start
		if ok and type(mod) ~= "table" then
			ok, err = false, "expected the module to return a table, got " .. type(mod)
		end
		if not ok then
			cryomods[path] = false
			errors[path] = err or "module not found"
			return
		end
		cryomods[path] = { name = found, mod = mod }
		clean(path, mod)

		if mod.name then
			names[mod.name] = path
			merged_hints = nil
		end
		collect_nested(mod)
	end

	local function require_all()
		repeat
			local before = vim.tbl_count(tried)
			-- a copy, as requiring one can add others
			for _, name in ipairs(vim.tbl_keys(mentioned)) do
				require_cryomod(name)
			end
		until before == vim.tbl_count(tried)
	end

	---Whether a module is mentioned as more than a dependor
	---@param spec Cryo.Spec | string
	local function is_known(spec)
		local path = spec_of.path(spec_of.normalize(spec))
		if not path then
			return true -- to have it reported
		end
		return hints_by_path()[spec_of.resolve(path, names)] ~= nil
	end

	---Collects those that turned out to be there
	---@return boolean found any
	local function collect_dependors()
		local waiting = dependors
		dependors = {}
		local found = false
		for _, dependor in ipairs(waiting) do
			if is_known(dependor.spec) then
				found = true
				collect_names({ [dependor.name] = dependor.spec })
			else
				table.insert(dependors, dependor)
			end
		end
		return found
	end

	---@param path string
	---@param fields table
	---@return Cryo.LoadedModule
	local function ensure(path, fields)
		if not modules[path] then
			modules[path] = vim.tbl_extend("error", {
				path = path,
				enabled = true,
				priority = 0,
				opts = {},
				events = {},
				executables = {},
				refs = {},
				sources = {},
				only_nested = true,
			}, fields)
			drafts[path] = { named = false, dependencies = {}, dependors = {}, submodules = {}, events = {} }
		end
		return modules[path]
	end

	local register

	---Adds what a spec, or a cryo module itself, says a module needs
	---@param m Cryo.LoadedModule
	---@param spec Cryo.Spec | Cryo.Module
	---@param file string Lua module this is written in
	local function add_nested(m, spec, file)
		local draft = drafts[m.path]
		-- by value, as these can have names
		vim.list_extend(draft.dependencies, vim.tbl_values(spec_of.list(spec.dependencies)))
		local known = {}
		for name, dependor in pairs(spec_of.list(spec.dependors)) do
			known[name] = is_known(dependor) and dependor or nil
		end
		vim.list_extend(draft.dependors, vim.tbl_values(known))
		vim.list_extend(draft.submodules, vim.tbl_values(spec_of.list(spec.submodules)))
		for _, field in ipairs({ "events", "cmd", "ft", "keys", "after" }) do
			local list = spec_of.list(spec[field])
			if list.mode or list.desc or list.when or list.pattern then
				list = { list } -- a single one with more about it, rather than a list
			end
			for _, value in ipairs(list) do
				table.insert(draft.events, { field = field, value = value })
			end
		end
		vim.list_extend(m.executables, spec_of.list(spec.executables))
		for _, list in ipairs({ spec_of.list(spec.dependencies), known, spec_of.list(spec.submodules) }) do
			register(list, { by = m.path, file = file })
		end
	end

	---@param owner Cryo.OptionSource? the module the specs are nested in, nil at the top level
	function register(list, owner)
		for name, spec in pairs(list) do
			spec = spec_of.normalize(spec)
			local short_path, written_path = spec_of.path(spec)
			if not short_path or not written_path then
				goto continue -- already reported by collect_names
			end
			local path = spec_of.resolve(short_path, names)
			local named = type(name) == "string"
			local cryomod = cryomods[path] or nil

			local m = ensure(path, {
				name = named and name or spec_of.simple_name(path),
				modnames = cryomod and cryomod.name or nil,
				forgive = spec.forgive,
			})
			if named and not drafts[path].named then
				m.name = name
				drafts[path].named = true
			end

			if not owner then
				m.only_nested = false
			end
			local source = owner or origin
			table.insert(m.sources, { by = source.by, file = source.file, opts = spec.opts })

			if spec.forgive ~= true then
				m.forgive = false
			end
			m.priority = math.max(m.priority, spec.priority or 0)
			m.opts = (cryomod and cryomod.mod.confmerge or merge)(m.opts, spec.opts or {})
			m.modnames = m.modnames or spec.modname
			-- `false` says something too, but a function says more
			if spec.setup ~= nil and not m.setup then
				m.setup = spec.setup
			end
			m.build = m.build or spec.build
			if m.lazy == nil then
				m.lazy = spec.lazy
			end
			for _, ref in ipairs({
				named and name or spec_of.simple_name(path),
				path,
				spec_of.simple_name(path),
				written_path,
			}) do
				m.refs[ref] = true
			end

			-- what a disabled module needs shouldn't be installed for it
			if spec_of.is_enabled(spec) then
				add_nested(m, spec, source.file)
			else
				m.enabled = false
			end
			::continue::
		end
	end

	---@param path string
	---@param name string what it was required as
	---@param mod Cryo.Module
	local function register_cryomod(path, name, mod)
		local m = ensure(path, { name = mod.name or spec_of.simple_name(path), modnames = name })
		m.module = name
		m.default_opts = mod.default_opts
		if mod.default_opts then
			table.insert(m.sources, 1, { by = "default", file = name, opts = mod.default_opts })
		end
		if m.lazy == nil then
			m.lazy = mod.lazy
		end
		-- copied, as a confmerge may modify its first argument
		m.opts = (mod.confmerge or merge)(vim.deepcopy(mod.default_opts or {}), m.opts)
		m.refs[path] = true
		m.refs[spec_of.simple_name(path)] = true
		add_nested(m, mod, name)
	end

	local function resolve_list(list)
		local res = {}
		for _, spec in pairs(list) do
			local path = spec_of.path(spec_of.normalize(spec))
			if path then
				table.insert(res, spec_of.resolve(path, names))
			end
		end
		return res
	end

	---@param path string
	---@param m Cryo.LoadedModule
	local function finish(path, m)
		if cryomods[path] == false and m.forgive ~= true then
			vim.notify(
				("Could not load cryo module at %s. If this can be ignored, set the `forgive` property for all references of it.\n%s"):format(
					path,
					errors[path]
				),
				vim.log.levels.ERROR
			)
			m.enabled = false
			m.error = errors[path]
			log.add("could not load: " .. errors[path], path, vim.log.levels.ERROR)
		end

		if m.enabled then
			m.modnames = m.modnames or spec_of.likely_modnames(path)
		end
		local hint = hints_by_path()[path] or { version = {}, conflicts = {} }
		for _, conflict in ipairs(hint.conflicts) do
			vim.notify(("%s is given %s"):format(path, conflict), vim.log.levels.WARN)
		end
		local version, label, err = spec_of.version(hint.version)
		if err then
			vim.notify(("%s: %s"):format(path, err), vim.log.levels.ERROR)
		end
		m.version, m.follows, m.pin, m.dir = version, label, hint.pin, hint.dir
		-- a branch moves on by itself, while these are only changed by the user
		m.fixed = label ~= nil and not vim.startswith(label, "branch ")
		m.dependencies = resolve_list(drafts[path].dependencies)
		m.dependors = resolve_list(drafts[path].dependors)
		m.submodules = resolve_list(drafts[path].submodules)

		local ctx = { names = names, modules = modules }
		local invalid = {}
		for _, event in ipairs(drafts[path].events) do
			local parsed = triggers.parse(event.field, event.value, ctx)
			vim.list_extend(m.events, parsed or {})
			if not parsed then
				table.insert(invalid, event)
			end
		end
		report_events(m, invalid, ctx)
		report_unknown(m, names)

		-- an explicit `lazy = false` wins over both of these
		if m.lazy == nil then
			m.lazy = m.only_nested or next(m.events) ~= nil
		end
		m.confmerge = cryomods[path] and cryomods[path].mod.confmerge or merge
		m.loaded = false
		m.stats = { find = times[path] or 0, packadd = 0, setup = 0 }
	end

	collect_names(specs)
	repeat
		while collect_dependors() do
		end
		require_all()
	until not collect_dependors()
	register(specs)
	for path, cryomod in pairs(cryomods) do
		if cryomod then
			register_cryomod(path, cryomod.name, cryomod.mod)
		end
	end

	local remotes = {}
	for path, m in pairs(modules) do
		finish(path, m)
		if spec_of.is_remote(path) and m.enabled and not m.dir then
			table.insert(remotes, path)
		end
	end
	return modules, without_clashes(modules, remotes), names
end

return M
