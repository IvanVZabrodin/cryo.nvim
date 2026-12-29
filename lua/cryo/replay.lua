-- Gives modules the event they were loaded on. Neovim doesn't run autocommands
-- that are added while their event is happening, so a plugin loaded on, say,
-- BufReadPost would miss the very file it was loaded for.
local M = {}

local log = require("cryo.log")

---events whose pattern isn't matched against a file or a buffer's option
local BY_PATTERN = {
	CmdlineChanged = true,
	CmdlineEnter = true,
	CmdlineLeave = true,
	CmdUndefined = true,
	ColorScheme = true,
	ColorSchemePre = true,
	FuncUndefined = true,
	MenuPopup = true,
	ModeChanged = true,
	OptionSet = true,
	QuickFixCmdPost = true,
	QuickFixCmdPre = true,
	Signal = true,
	User = true,
}

---Only autocommands made through the API have an id
local function key(au)
	return au.id
		or table.concat(
			{ au.group or "", au.pattern or "", au.buffer or "", au.command or "", tostring(au.callback) },
			"\0"
		)
end

---@param event string
---@return table<any, boolean> autocommands that exist now, to be given to `run`
function M.snapshot(event)
	local seen = {}
	for _, au in ipairs(vim.api.nvim_get_autocmds({ event = event })) do
		seen[key(au)] = true
	end
	return seen
end

local function matches(au, ev)
	if au.buflocal then
		return au.buffer == ev.buf
	elseif au.pattern == "*" or au.pattern == ev.match then
		return true
	elseif BY_PATTERN[ev.event] or ev.event == "FileType" then
		return vim.fn.match(ev.match, vim.fn.glob2regpat(au.pattern)) >= 0
	end
	-- without a slash, only the name of the file has to match
	local file = au.pattern:find("/", 1, true) and ev.match or vim.fs.basename(ev.match)
	return vim.fn.match(file, vim.fn.glob2regpat(au.pattern)) >= 0
end

---Runs one autocommand by itself, which Neovim has no function for
local function run_one(au, ev)
	if not matches(au, ev) then
		return
	end
	local function call()
		if type(au.callback) == "function" then
			return au.callback(vim.tbl_extend("force", ev, { id = au.id, group = au.group }))
		elseif au.callback then
			return vim.fn[au.callback]()
		end
		vim.cmd(au.command)
	end
	local result
	if vim.api.nvim_get_current_buf() == ev.buf or not vim.api.nvim_buf_is_valid(ev.buf) then
		result = call()
	else
		result = vim.api.nvim_buf_call(ev.buf, call)
	end
	if au.id and (au.once or result == true) then
		pcall(vim.api.nvim_del_autocmd, au.id)
	end
end

---Runs the autocommands for an event that were added since the snapshot
---@param ev vim.api.keyset.create_autocmd.callback_args
---@param before table<any, boolean>
function M.run(ev, before)
	local new, mixed = {}, {}
	for _, au in ipairs(vim.api.nvim_get_autocmds({ event = ev.event })) do
		if not before[key(au)] then
			table.insert(new, au)
		elseif au.group then
			mixed[au.group] = true
		end
	end

	local done = {}
	for _, au in ipairs(new) do
		local ok, err = true, nil
		if not au.group or mixed[au.group] then
			ok, err = pcall(run_one, au, ev)
		elseif not done[au.group] then
			-- everything in the group is new, so Neovim can run it as a whole
			done[au.group] = true
			local opts = { group = au.group, data = ev.data, modeline = false }
			if BY_PATTERN[ev.event] or not vim.api.nvim_buf_is_valid(ev.buf) then
				opts.pattern = ev.match
			else
				opts.buffer = ev.buf
			end
			ok, err = pcall(vim.api.nvim_exec_autocmds, ev.event, opts)
		end
		if not ok then
			local message = ("error while repeating %s: %s"):format(ev.event, err)
			log.add(message, nil, vim.log.levels.ERROR)
			vim.notify(message, vim.log.levels.ERROR)
		end
	end
end

return M
