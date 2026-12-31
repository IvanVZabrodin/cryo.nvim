-- Finds likely mistakes, for the health tab and `:checkhealth`
local M = {}

local loader = require("cryo.loader")
local data = require("cryo.manager.data")

---@class Cryo.Problem
---@field level "error" | "warn" | "info"
---@field title string
---@field detail string
---@field module Cryo.LoadedModule?
---@field option { m: Cryo.LoadedModule, keys: string[] }?
---@field tab string? where to do something about it

---The number of single character edits between two words
---@return integer
local function distance(a, b)
	local previous = {}
	for j = 0, #b do
		previous[j] = j
	end
	for i = 1, #a do
		local current = { [0] = i }
		for j = 1, #b do
			local cost = a:byte(i) == b:byte(j) and 0 or 1
			current[j] = math.min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
		end
		previous = current
	end
	return previous[#b]
end

---@param word string
---@param known string[]
---@return string? the known word this was probably meant to be
local function similar(word, known)
	local best, best_distance
	for _, other in ipairs(known) do
		local d = distance(word:lower(), other:lower())
		if not best or d < best_distance then
			best, best_distance = other, d
		end
	end
	return best and #word > 3 and best_distance <= 2 and best or nil
end

---@param t table
---@return string[] sorted; other keys can't be compared with these
local function string_keys(t)
	local res = vim.tbl_filter(function(key) return type(key) == "string" end, vim.tbl_keys(t))
	table.sort(res)
	return res
end

local ORDER = { error = 1, warn = 2, info = 3 }

local checks = {}

function checks.failed(add)
	for _, m in ipairs(data.modules()) do
		if m.error then
			add({ level = "error", title = m.name .. " failed to load", detail = m.error, module = m, tab = "log" })
		end
	end
end

function checks.disabled_dependencies(add)
	for _, m in ipairs(data.modules()) do
		for _, path in ipairs(m.enabled and data.needs(m.path) or {}) do
			local dep = loader.modules[path]
			if data.state(dep) == "disabled" then
				add({
					level = "warn",
					title = ("%s needs %s, which is turned off"):format(m.name, dep.name),
					detail = "It may not work without it.",
					module = dep,
				})
			end
		end
	end
end

function checks.cycles(add)
	for _, cycle in ipairs(loader.graph.cycles) do
		add({
			level = "warn",
			title = "Circular dependency",
			detail = table.concat(vim.tbl_map(data.name, cycle), " → ")
				.. "\n\nThese can't all be loaded before each other. Make one of them a submodule, or remove a dependency.",
			module = loader.modules[cycle[1]],
			tab = "tree",
		})
	end
end

function checks.useless_events(add)
	for _, m in ipairs(data.modules()) do
		if next(m.events) and m.at_startup and m.reason.kind == "dependency" then
			add({
				level = "warn",
				title = ("The events of %s have no effect"):format(m.name),
				detail = ("It waits for %s, but was loaded at startup because %s depends on it. "):format(
					data.events(m),
					data.name(m.reason.by)
				) .. "If it isn't needed right away, list it under `submodules` instead of `dependencies`.",
				module = m,
			})
		end
	end
end

function checks.names(add)
	local by_name = {} ---@type table<string, Cryo.LoadedModule[]>
	for _, m in ipairs(data.modules()) do
		by_name[m.name] = by_name[m.name] or {}
		table.insert(by_name[m.name], m)
	end
	for name, modules in vim.spairs(by_name) do
		if #modules > 1 then
			local paths = vim.tbl_map(function(m) return m.path end, modules)
			table.sort(paths)
			add({
				level = "warn",
				title = ("%d modules are called %s"):format(#modules, name),
				detail = table.concat(paths, "\n")
					.. ("\n\nAll of them get the options under `%s`. Give one another name, like `name = { path }`."):format(
						name
					),
				module = modules[1],
			})
		end
	end
end

function checks.old_events(add)
	for _, m in ipairs(data.modules()) do
		local fields = {}
		for field, values in vim.spairs(m.old_events) do
			local value = #values == 1 and values[1] or values
			table.insert(fields, ("%s = %s"):format(field, data.inspect(value)))
		end
		if #fields > 0 then
			add({
				level = "info",
				title = ("%s has more than autocommand events in `events`"):format(m.name),
				detail = "This still works, but a typo in it goes unnoticed. Write this instead:\n\n"
					.. table.concat(fields, "\n"),
				module = m,
			})
		end
	end
end

function checks.options(add)
	local names = {}
	for _, m in pairs(loader.modules) do
		table.insert(names, m.name)
	end
	for _, key in ipairs(string_keys(loader.options)) do
		if key ~= "modules" and key ~= "cryo" and not vim.list_contains(names, key) then
			local path = loader.names[key]
			local meant = path and data.name(path) or similar(key, names)
			add({
				level = "warn",
				title = ("%s configures `%s`, but no module has that name"):format(loader.origin.by, key),
				detail = "These options are ignored." .. (meant and ("\n\nDid you mean `%s`?"):format(meant) or ""),
			})
		end
	end

	-- only reports likely typos: modules needn't list every option they accept
	local function compare(m, opts, defaults, keys)
		if type(opts) ~= "table" or type(defaults) ~= "table" or vim.islist(defaults) then
			return
		end
		for _, key in ipairs(string_keys(opts)) do
			local path = vim.list_extend(vim.list_slice(keys), { key })
			if defaults[key] ~= nil then
				compare(m, opts[key], defaults[key], path)
			else
				local meant = similar(key, string_keys(defaults))
				if meant then
					add({
						level = "warn",
						title = ("%s has no option `%s`"):format(m.name, table.concat(path, ".")),
						detail = ("Did you mean `%s`?"):format(meant),
						option = { m = m, keys = path },
					})
				end
			end
		end
	end
	for _, m in ipairs(data.modules()) do
		if m.default_opts then
			compare(m, data.final_options(m), m.default_opts, {})
		end
	end
end

function checks.blocked(add)
	for _, m in ipairs(data.modules()) do
		if data.state(m) == "blocked" then
			add({
				level = "warn",
				title = ("%s is blocked by %s"):format(m.name, data.name(m.blocked)),
				detail = "It needs that module, which failed to load. Once that works, this is loaded too. "
					.. "If it can do without it, list it under `submodules` instead of `dependencies`.",
				module = m,
			})
		end
	end
end

---Mentions of a module that set the same option to different values. These are
---merged in no particular order, so either may win.
function checks.conflicts(add)
	local function is_group(value) return type(value) == "table" and next(value) ~= nil and not vim.islist(value) end

	for _, m in ipairs(data.modules()) do
		local combines = data.has_confmerge(m)
		local top = loader.options[m.name]
		local seen = {} ---@type table<string, { value: any, source: Cryo.OptionSource }>
		local function visit(opts, keys, source)
			for key, value in pairs(opts) do
				local path = vim.list_extend(vim.list_slice(keys), { key })
				if is_group(value) then
					visit(value, path, source)
				-- lists may be joined by the module, and the top level always wins
				elseif
					not (combines and type(value) == "table")
					and (type(top) ~= "table" or vim.tbl_get(top, unpack(path)) == nil)
				then
					local id = table.concat(vim.tbl_map(tostring, path), ".")
					local other = seen[id]
					if other and not vim.deep_equal(other.value, value) then
						add({
							level = "warn",
							title = ("%s gets two values for `%s`"):format(m.name, id),
							detail = ("%s from %s, and %s from %s. It's undefined which of them wins. "):format(
								data.inspect(other.value),
								data.name(other.source.by),
								data.inspect(value),
								data.name(source.by)
							) .. ("Set it under `%s` at the top level of %s to decide."):format(
								m.name,
								loader.origin.by
							),
							option = { m = m, keys = path },
						})
					end
					seen[id] = other or { value = value, source = source }
				end
			end
		end
		for _, source in ipairs(m.sources) do
			if source.by ~= "default" and type(source.opts) == "table" then
				visit(source.opts, {}, source)
			end
		end
	end
end

function checks.executables(add)
	for _, m in ipairs(data.modules()) do
		for _, wanted in ipairs(m.enabled and m.executables or {}) do
			local names = type(wanted) == "table" and wanted or { wanted }
			if not vim.iter(names):any(function(name) return vim.fn.executable(name) == 1 end) then
				add({
					level = "warn",
					title = ("%s needs %s, which wasn't found"):format(m.name, table.concat(names, " or ")),
					detail = "Install it, and make sure that it's in $PATH.",
					module = m,
				})
			end
		end
	end
end

function checks.builds(add)
	for name, state in vim.spairs(require("cryo.build").unfinished()) do
		add({
			level = "error",
			title = name .. " isn't built",
			detail = (state.error or "Its build was interrupted.")
				.. ("\n\nTry again with `:Cryo build %s`."):format(name),
			tab = "updates",
		})
	end
end

function checks.slower(add)
	local history = require("cryo.history")
	for _, change in ipairs(history.regressions(history.read())) do
		add({
			level = "info",
			title = (change.path and data.name(change.path) or "Startup") .. " takes longer than before",
			detail = ("%s in the last few startups, and usually %s before those."):format(
				data.ms(change.now),
				data.ms(change.before)
			),
			tab = "profile",
		})
	end
end

function checks.bisect(add)
	local bisect = require("cryo.bisect")
	local state = bisect.read()
	if state then
		add({ level = "info", title = "A bisect is running", detail = bisect.describe(state) })
	end
end

---Modules can have checks of their own
function checks.modules(add)
	for _, m in ipairs(data.modules()) do
		local module = m.loaded and m.module and package.loaded[m.module]
		if type(module) == "table" and type(module.health) == "function" then
			local ok, err = pcall(
				module.health,
				function(problem)
					add({
						level = ORDER[problem.level] and problem.level or "warn",
						title = tostring(problem.title or m.name .. " reports a problem"),
						detail = tostring(problem.detail or ""),
						module = problem.module or m,
						option = problem.option,
						tab = problem.tab,
					})
				end,
				data.final_options(m)
			)
			if not ok then
				add({ level = "error", title = m.name .. " could not be checked", detail = tostring(err), module = m })
			end
		end
	end
end

function checks.unused(add)
	if loader.incomplete() then
		return -- everything may seem to be
	end
	local ok, packs = pcall(function() return require("cryo.manager.pack").list() end)
	if not ok then
		return add({ level = "error", title = "Could not list the installed plugins", detail = tostring(packs) })
	end
	for _, pack in ipairs(packs) do
		if not pack.used then
			add({
				level = "info",
				title = ("%s is installed, but nothing uses it"):format(pack.name),
				detail = "It can be removed in the updates tab.",
				tab = "updates",
			})
		end
	end
end

function checks.git(add)
	if vim.fn.executable("git") == 0 then
		add({
			level = "error",
			title = "git was not found",
			detail = "Plugins can't be installed or updated without it.",
		})
	end
end

---@return Cryo.Problem[] most serious first
function M.check()
	local res = {}
	local function add(problem) table.insert(res, problem) end
	for name, check in vim.spairs(checks) do
		local ok, err = pcall(check, add)
		if not ok then
			add({ level = "error", title = ("The check for %s failed"):format(name), detail = tostring(err) })
		end
	end
	table.sort(res, function(a, b)
		if a.level ~= b.level then
			return ORDER[a.level] < ORDER[b.level]
		end
		return a.title < b.title
	end)
	return res
end

return M
