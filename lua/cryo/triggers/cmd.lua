-- A user command, which exists from the start and is run after loading
local M = {}

---commands that only exist to load the modules that make the real ones
---@type table<string, boolean>
local stubs = {}

---@param value any
---@return Cryo.Trigger[]?
function M.parse(value)
	-- anything else is refused by Neovim
	local name = type(value) == "string" and value:match("^:?(%u%w*)$")
	return name and { { kind = "cmd", id = ":" .. name, name = name } } or nil
end

---@param trigger Cryo.Trigger
function M.disarm(trigger)
	if stubs[trigger.name] then
		stubs[trigger.name] = nil
		pcall(vim.api.nvim_del_user_command, trigger.name)
	end
end

---@param trigger Cryo.Trigger
---@return boolean
function M.is_free(trigger) return vim.api.nvim_get_commands({})[trigger.name] == nil end

---@param trigger Cryo.Trigger
---@param load fun(): string[]
---@param paths string[]
function M.arm(trigger, load, paths)
	local name = trigger.name
	stubs[name] = true
	vim.api.nvim_create_user_command(name, function(args)
		local problems = load()
		if stubs[name] then
			vim.notify((":%s can't be used yet. %s"):format(name, table.concat(problems, ", ")), vim.log.levels.WARN)
			return
		end
		local info = vim.api.nvim_buf_get_commands(0, {})[name] or vim.api.nvim_get_commands({})[name]
		if not info then
			vim.notify(
				("%s was loaded, but has no command :%s"):format(table.concat(paths, ", "), name),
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
			return stubs[name] and {} or vim.fn.getcompletion(line, "cmdline")
		end,
	})
end

---@param trigger Cryo.Trigger
function M.simulate(trigger) vim.cmd(trigger.name) end

return M
