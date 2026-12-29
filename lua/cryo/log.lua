-- What happened to modules, shown in the log tab of `:Cryo`. Also kept in a file,
-- as what went wrong in a session is often only looked for in the next one.
local M = {}

local state = require("cryo.state")

M.path = state.path("log.jsonl")
M.limit = 256 * 1024 -- bytes, after which the older half is dropped

---@class Cryo.LogEntry
---@field time integer unix time
---@field level integer from `vim.log.levels`
---@field module string? path
---@field message string
---@field trace string?
---@field frames { file: string, line: integer }[]? where the error came from, innermost first
---@field session string? only for those read from the file

---@type Cryo.LogEntry[]
M.entries = {}

---@type string? nil until `start`, before which nothing is written
local session
local written = 0

---Drops the older half of a file that has become too long
local function trim()
	local stat = vim.uv.fs_stat(M.path)
	if not stat or stat.size <= M.limit then
		return
	end
	local lines = {}
	for line in io.lines(M.path) do
		table.insert(lines, line)
	end
	state.write(M.path, table.concat(lines, "\n", math.floor(#lines / 2) + 1) .. "\n")
end

---Writes what isn't in the file yet. Failing to is not worth bothering anyone about.
function M.flush()
	if not session or written >= #M.entries then
		return
	end
	local lines = {}
	for i = written + 1, #M.entries do
		local ok, line = pcall(vim.json.encode, vim.tbl_extend("force", M.entries[i], { session = session }))
		if ok then
			table.insert(lines, line .. "\n")
		end
	end
	written = #M.entries
	vim.fn.mkdir(vim.fs.dirname(M.path), "p")
	local file = io.open(M.path, "a")
	if file then
		-- in one go, as several instances may write at once
		file:write(table.concat(lines))
		file:close()
		pcall(trim)
	end
end

---Begins keeping the log in the file. Errors are written immediately, and the
---rest once there's time.
function M.start()
	session = ("%d.%d"):format(os.time(), vim.uv.os_getpid())
	vim.api.nvim_create_autocmd("UIEnter", {
		once = true,
		callback = vim.schedule_wrap(function()
			M.flush()
			vim.api.nvim_create_autocmd("VimLeavePre", { callback = M.flush })
		end),
	})
end

---@return Cryo.LogEntry[] entries of other sessions, the latest session first
function M.past()
	local file = io.open(M.path, "r")
	if not file then
		return {}
	end
	local sessions, by_id = {}, {}
	for line in file:lines() do
		local ok, entry = pcall(vim.json.decode, line)
		if ok and type(entry) == "table" and entry.message and entry.session ~= session then
			local id = entry.session or ""
			if not by_id[id] then
				by_id[id] = {}
				table.insert(sessions, by_id[id])
			end
			table.insert(by_id[id], entry)
		end
	end
	file:close()
	local res = {}
	for i = #sessions, 1, -1 do
		vim.list_extend(res, sessions[i])
	end
	return res
end

---@param message string
---@param module string?
---@param level integer?
---@param extra { trace: string?, frames: table? }?
function M.add(message, module, level, extra)
	level = level or vim.log.levels.INFO
	table.insert(M.entries, {
		time = os.time(),
		level = level,
		module = module,
		message = message,
		trace = extra and extra.trace,
		frames = extra and extra.frames,
	})
	if level >= vim.log.levels.ERROR then
		-- Neovim may not live long enough to do so later
		if vim.in_fast_event() then
			vim.schedule(M.flush)
		else
			M.flush()
		end
	end
end

return M
