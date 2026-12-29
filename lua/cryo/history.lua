-- Remembers how long past startups took
local M = {}

local bisect = require("cryo.bisect")
local loader = require("cryo.loader")
local state = require("cryo.state")

M.path = state.path("startups.json")
M.limit = 50

---@class Cryo.Startup
---@field time integer unix time
---@field total number milliseconds
---@field modules table<string, number> milliseconds by path

---@return Cryo.Startup[] oldest first
function M.read()
	local res = state.read(M.path)
	return res and vim.islist(res) and res or {}
end

---@return Cryo.Startup? nil before startup has finished
function M.current()
	if not loader.timing.finish then
		return nil
	end
	local modules = {}
	for path, m in pairs(loader.modules) do
		-- what was loaded since then isn't part of startup
		if m.loaded and m.reason.kind ~= "event" and m.reason.kind ~= "manual" then
			modules[path] = M.round((m.stats.find + m.stats.packadd + m.stats.setup) / 1e6)
		end
	end
	return { time = os.time(), total = M.round((loader.timing.finish - loader.timing.start) / 1e6), modules = modules }
end

function M.round(ms) return math.floor(ms * 100 + 0.5) / 100 end

---Adds this startup to the file. Failing to is not worth bothering anyone about.
function M.record()
	if bisect.active then
		return -- with modules turned off, this startup says nothing about others
	end
	local current = M.current()
	if not current then
		return
	end
	local all = M.read()
	table.insert(all, current)
	all = vim.list_slice(all, math.max(1, #all - M.limit + 1))
	state.write(M.path, vim.json.encode(all))
end

local RECENT, BEFORE = 3, 5

---What takes longer than it used to. Compares the last few startups to all others,
---so that a single slow one isn't reported.
---@param all Cryo.Startup[]
---@return { path: string?, before: number, now: number }[] slowest first, without a path for the total
function M.regressions(all)
	if #all < RECENT + BEFORE then
		return {}
	end
	local res = {}
	---@param min number smaller differences don't matter
	local function compare(path, min, get)
		local before, now = {}, {}
		for i, startup in ipairs(all) do
			table.insert(i > #all - RECENT and now or before, get(startup))
		end
		if #now == RECENT and #before >= BEFORE then
			local a, b = M.median(before), M.median(now)
			if b - a >= min and b >= a * 1.25 then
				table.insert(res, { path = path, before = a, now = b })
			end
		end
	end
	compare(nil, 10, function(startup) return startup.total end)
	for path in pairs(all[#all].modules) do
		compare(path, 2, function(startup) return startup.modules[path] end)
	end
	table.sort(res, function(a, b) return a.now - a.before > b.now - b.before end)
	return res
end

---@param values number[]
---@return number?
function M.median(values)
	if #values == 0 then
		return nil
	end
	values = vim.list_slice(values)
	table.sort(values)
	local mid = math.floor(#values / 2)
	return #values % 2 == 1 and values[mid + 1] or (values[mid] + values[mid + 1]) / 2
end

return M
