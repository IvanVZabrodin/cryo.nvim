-- Runs the `build` steps of plugins after they were installed or updated
local M = {}

local loader = require("cryo.loader")
local log = require("cryo.log")
local spec = require("cryo.spec")
local state = require("cryo.state")

---plugins whose build didn't finish, so that this is still known after a restart
M.path = state.path("builds.json")

local TIMEOUT = 10 * 60 * 1000

---@alias Cryo.BuildStep string | fun(plugin: { name: string, path: string })

---names of the plugins installed during startup, or nil once that's over
---@type string[]?
local installed = {}
---the step to go on with after startup, by module path
---@type table<string, integer>
local remaining = {}

---@param name string
---@param result { error: string? }? nil if it has been built
local function remember(name, result)
	local all = state.read(M.path) or {}
	if all[name] == nil and result == nil then
		return
	end
	all[name] = result
	if next(all) == nil then
		os.remove(M.path)
	else
		state.write(M.path, vim.json.encode(all))
	end
end

---@param name string of a plugin
---@return Cryo.LoadedModule?
local function find(name)
	for path, m in pairs(loader.modules) do
		if not m.clash and (m.dir or spec.is_remote(path)) and spec.repo_name(path) == name then
			return m
		end
	end
end

---@return table<string, { error: string? }> by plugin name, without those that no longer have a `build`
function M.unfinished()
	local res = {}
	for name, result in pairs(state.read(M.path) or {}) do
		local m = find(name)
		res[name] = m and m.build and result or nil
	end
	return res
end

---Keeps in mind that a plugin has to be built once it's on again
---@param name string
---@return boolean off
local function postpone(name)
	local m = find(name)
	if not (m and m.build and m.excluded) then
		return false
	end
	remember(name, { error = ("It was installed or updated while turned off by %s."):format(m.excluded) })
	return true
end

local function plugin_dir(m) return m.dir or spec.install_dir(spec.repo_name(m.path)) end

---@return Cryo.BuildStep[]
local function steps(m) return type(m.build) == "table" and m.build or { m.build } end

local function in_shell(step) return type(step) == "string" and step:sub(1, 1) ~= ":" end

---Runs steps from `first`, until one fails
---@param m Cryo.LoadedModule
---@param first integer
---@param only_shell boolean stop before the first step that needs the plugin loaded
---@param done fun(err: string?, next: integer?) `next` is set if it stopped early
local function run(m, first, only_shell, done)
	local name = spec.repo_name(m.path)
	local list = steps(m)

	local function fail(err)
		err = vim.trim(err)
		remember(name, { error = err })
		log.add("build failed: " .. err, m.path, vim.log.levels.ERROR)
		vim.notify(("building %s failed:\n%s"):format(m.name, err), vim.log.levels.ERROR)
		done(err)
	end

	local function go(i)
		local step = list[i]
		if step == nil then
			remember(name, nil)
			log.add("built", m.path)
			return done()
		elseif in_shell(step) then
			local command = vim.list_extend({ vim.o.shell }, vim.split(vim.o.shellcmdflag, "%s+", { trimempty = true }))
			table.insert(command, step)
			local ok, err = pcall(
				vim.system,
				command,
				{ cwd = plugin_dir(m), text = true, timeout = TIMEOUT },
				vim.schedule_wrap(function(res)
					if res.code == 0 then
						return go(i + 1)
					end
					local output = vim.trim((res.stdout or "") .. "\n" .. (res.stderr or ""))
					fail(("`%s` failed with code %d\n%s"):format(step, res.code, output))
				end)
			)
			return not ok and fail(tostring(err)) or nil
		elseif only_shell then
			return done(nil, i)
		end

		if not m.loaded then
			loader.start({ m.path }, { kind = "build" })
		end
		if not m.loaded then
			return fail("it has to be loaded for this, but couldn't be")
		end
		local ok, err = pcall(function()
			if type(step) == "function" then
				step({ name = name, path = plugin_dir(m) })
			else
				vim.cmd(step:sub(2))
			end
		end)
		if not ok then
			return fail(tostring(err))
		end
		go(i + 1)
	end
	go(first)
end

---Builds plugins now, without waiting for it
---@param names string[] of plugins; those without `build` are skipped
---@param done fun(failed: integer, built: integer)?
function M.run(names, done)
	local list = {}
	for _, name in ipairs(names) do
		local m = find(name)
		if m and m.build and m.enabled then
			table.insert(list, m)
		end
	end
	local left, failed = #list, 0
	if left == 0 then
		return done and done(0, 0)
	end
	for _, m in ipairs(list) do
		remember(spec.repo_name(m.path), {})
		run(m, 1, false, function(err)
			left, failed = left - 1, failed + (err and 1 or 0)
			if left == 0 and done then
				done(failed, #list - failed)
			end
		end)
	end
end

---Follows what vim.pack does. Has to be called before anything is installed.
function M.watch()
	vim.api.nvim_create_autocmd("PackChanged", {
		group = vim.api.nvim_create_augroup("CryoBuild", { clear = true }),
		callback = function(ev)
			local name = ev.data.spec.name
			local m = find(name)
			if m and m.dir then
				return -- this is about the installed copy, which isn't used
			end
			if ev.data.kind == "delete" then
				vim.schedule(function() remember(name, nil) end)
			elseif installed then
				table.insert(installed, name)
			else
				vim.schedule(function()
					if not postpone(name) then
						M.run({ name })
					end
				end)
			end
		end,
	})
end

---Runs what plugins may need before they can be loaded, and waits for it
---@param on_start fun(names: string[])?
function M.before_load(on_start)
	local list = {}
	for _, name in ipairs(installed or {}) do
		local m = find(name)
		if not postpone(name) and m and m.build and m.enabled then
			table.insert(list, m)
		end
	end
	installed = nil
	if #list == 0 then
		return
	end
	if on_start then
		on_start(vim.tbl_map(function(m) return m.name end, list))
	end
	local left = #list
	for _, m in ipairs(list) do
		remember(spec.repo_name(m.path), {})
		run(m, 1, true, function(_, next_step)
			left = left - 1
			remaining[m.path] = next_step
		end)
	end
	vim.wait(TIMEOUT, function() return left == 0 end, 20)
end

---Runs the steps that need the plugin itself
function M.after_load()
	for path, step in pairs(remaining) do
		local m = loader.modules[path]
		vim.schedule(function()
			run(m, step, false, function() end)
		end)
	end
	remaining = {}
end

return M
