-- Finds the module causing a problem, by turning off half of those it could be at
-- each start. Also `CRYO_SAFE=1 nvim`, which loads none at all.
local M = {}

local loader = require("cryo.loader")
local state_file = require("cryo.state")

M.path = state_file.path("bisect.json")

---Whether some modules are turned off by this, so that times aren't comparable
M.active = false

---@class Cryo.Bisect
---@field suspects string[] paths of the modules it could be, dependencies first
---@field off string[] paths of the modules turned off, for the next start
---@field verify boolean? the last suspect is off, to see whether it's really that

---@return Cryo.Bisect?
function M.read()
	local res = state_file.read(M.path)
	return res and res.suspects and res.off and res or nil
end

---@param state Cryo.Bisect
local function write(state)
	local err = state_file.write(M.path, vim.json.encode(state))
	if err then
		error("could not save the state of the bisect: " .. err, 0)
	end
end

local function name(path)
	local m = loader.modules[path]
	return m and m.name or path
end

---These, and all modules that can't work without them
---@param paths string[]
---@return table<string, boolean> without those the user turned off
local function with_dependents(paths)
	local res = {}
	for _, path in ipairs(paths) do
		res[path] = true
	end
	local changed = true
	while changed do
		changed = false
		for path, m in pairs(loader.modules) do
			if
				not res[path]
				and (m.enabled or m.excluded)
				and vim.iter(m.dependencies):any(function(dep) return res[dep] end)
			then
				res[path], changed = true, true
			end
		end
	end
	return res
end

---@param suspects string[]
---@return Cryo.Bisect? nil if they can't be told apart
local function split(suspects)
	if #suspects == 1 then
		return { suspects = suspects, off = vim.tbl_keys(with_dependents(suspects)), verify = true }
	end
	-- What needs a module comes after it, so the end of the list can be turned off
	-- without affecting the start of it. Only a circular dependency breaks that.
	for from = math.floor(#suspects / 2) + 1, #suspects do
		local off = with_dependents(vim.list_slice(suspects, from))
		if vim.iter(suspects):any(function(path) return not off[path] end) then
			return { suspects = suspects, off = vim.tbl_keys(off) }
		end
	end
end

---@param suspects string[]
---@return string message
local function continue(suspects)
	local state = split(suspects)
	if not state then
		M.stop()
		return "It's one of these, which depend on each other: " .. table.concat(vim.tbl_map(name, suspects), ", ")
	end
	write(state)
	return M.describe(state)
end

---@param state Cryo.Bisect
---@return string
function M.describe(state)
	local what = state.verify
			and ("%s is the last suspect, and is off at the next start"):format(name(state.suspects[1]))
		or ("%d suspects left, and %d modules are off at the next start"):format(#state.suspects, #state.off)
	return what .. ". Restart, then run `:Cryo bisect good` if the problem is gone, or `:Cryo bisect bad` if it isn't."
end

---@return string message
function M.start()
	local suspects = {}
	for _, path in ipairs(loader.graph:filter(true)) do
		local m = loader.modules[path]
		if m and (m.enabled or m.excluded) then
			table.insert(suspects, path)
		end
	end
	if #suspects == 0 then
		return "There are no modules to look through."
	end
	return continue(suspects)
end

---@param gone boolean whether the problem is gone with these modules off
---@return string message
function M.answer(gone)
	local state = M.read()
	if not state then
		return "Nothing is being looked for, start with `:Cryo bisect`."
	end
	-- the ones turned off at this start, and not only planned for the next one
	for _, path in ipairs(state.off) do
		local m = loader.modules[path]
		if m and (m.enabled or m.excluded == "safe mode") then
			return "Restart first, as " .. M.describe(state)
		end
	end

	local off = {}
	for _, path in ipairs(state.off) do
		off[path] = true
	end
	local suspects = vim.tbl_filter(function(path) return (off[path] == true) == gone end, state.suspects)
	if gone and #suspects == 1 then
		M.stop()
		return ("%s causes it. Everything is on again after a restart."):format(name(suspects[1]))
	elseif #suspects == 0 then
		M.stop()
		return "No single module causes it. Everything is on again after a restart."
	end
	return continue(suspects)
end

function M.stop() os.remove(M.path) end

---Turns modules off for this session, before any is loaded
function M.apply()
	local safe = vim.env.CRYO_SAFE
	if safe and safe ~= "" and safe ~= "0" then
		M.active = true
		for _, m in pairs(loader.modules) do
			if m.enabled then
				m.enabled, m.excluded = false, "safe mode"
			end
		end
		loader.remotes = {}
		vim.schedule(function() vim.notify("safe mode: no modules are loaded", vim.log.levels.WARN) end)
		return
	end

	local state = M.read()
	if not state then
		return
	end
	M.active = true
	for _, path in ipairs(state.off) do
		local m = loader.modules[path]
		if m and m.enabled then
			m.enabled, m.excluded = false, "bisect"
		end
	end
	vim.schedule(
		function()
			vim.notify(
				("bisecting: %d modules are off, %d suspects left. `:Cryo bisect good` if the problem is gone, `bad` if not, `stop` to end this."):format(
					#state.off,
					#state.suspects
				),
				vim.log.levels.WARN
			)
		end
	)
end

return M
