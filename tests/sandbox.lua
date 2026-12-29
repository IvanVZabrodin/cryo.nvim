-- Shared by the specs, which drive the whole package manager
-- with real keys. They do so in a separate neovim, that has its own config,
-- plugins and remotes. Nothing outside a temporary folder is touched, and nothing
-- is downloaded.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))
local box = vim.fn.tempname()
local config = box .. "/config/nvim"

local function write(path, text)
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	local file = assert(io.open(path, "w"))
	file:write(text)
	file:close()
end

local function read(path)
	local file = io.open(path, "r")
	return file and file:read("*a")
end

local function git(repo, ...)
	local res = vim.system({
		"git",
		"-c",
		"user.name=test",
		"-c",
		"user.email=test@localhost",
		"-c",
		"commit.gpgsign=false",
		"-c",
		"init.defaultBranch=main",
		...,
	}, { cwd = repo, text = true, env = { GIT_CONFIG_GLOBAL = "/dev/null" } }):wait()
	assert(res.code == 0, res.stderr)
	return vim.trim(res.stdout)
end

local function commit(name, message, text)
	local repo = box .. "/remotes/acme/" .. name
	write(
		repo .. "/lua/" .. name .. ".lua",
		text or ("return { setup = function(o) _G.got = _G.got or {}; _G.got.%s = o end }\n"):format(name)
	)
	write(repo .. "/version", message)
	if not vim.uv.fs_stat(repo .. "/.git") then
		git(repo, "init", "-q")
	end
	git(repo, "add", "-A")
	git(repo, "commit", "-q", "-m", message)
end

local OPTIONS = [[
return {
	cryo = { animate = false },
	modules = {
		alpha = { "acme/alpha", opts = { size = 1, view = { wide = true } }, dependencies = { "acme/base" } },
		sleepy = { "acme/sleepy", events = { "InsertEnter" }, dependencies = { "acme/pillow" } },
		broken = { "acme/broken" },
		here = { "here" },
		%s
	},
	alpha = {
		size = 2,
	},
	here = { widht = 5 },
	alhpa = {},
}
]]

for _, name in ipairs({ "alpha", "base", "sleepy", "pillow", "extra" }) do
	commit(name, "first")
end
commit("broken", "first", "local M = {}\nfunction M.setup()\n\terror('oh no')\nend\nreturn M\n")
-- ui2, as a "Press ENTER" prompt would block everything
local INIT = 'require("vim._core.ui2").enable({})\n'
write(config .. "/init.lua", INIT .. 'require("cryo").setup("options")\n')
write(config .. "/lua/options.lua", OPTIONS:format('extra = { "acme/extra" },'))
write(
	config .. "/lua/here.lua",
	"return { default_opts = { width = 3, colour = 'red' }, setup = function(o) _G.here = o end }\n"
)
vim.uv.fs_symlink(root .. "/lua/cryo", config .. "/lua/cryo")

local job, chan

---Runs Lua in the other neovim
local function lua(code, ...) return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... }) end

local function keys(input)
	vim.rpcrequest(chan, "nvim_input", input)
	-- answered only after the input was handled
	vim.rpcrequest(chan, "nvim_eval", "1")
	vim.wait(30)
	vim.rpcrequest(chan, "nvim_eval", "1")
end

local function stop()
	if job then
		pcall(vim.rpcnotify, chan, "nvim_command", "qa!")
		-- The channel closes once it's done with everything, VimLeavePre included. Its
		-- UI is another process, which would wait a second for a terminal to answer.
		vim.wait(3000, function() return vim.tbl_isempty(vim.api.nvim_get_chan_info(chan)) end, 5)
		vim.fn.jobstop(job)
		vim.fn.jobwait({ job }, 3000)
		job = nil
	end
end

local starts = 0
---more environment variables for the next start
local extra_env = {}

local function start()
	stop()
	starts = starts + 1
	local socket = ("%s/%d.sock"):format(box, starts)
	-- in a terminal, so that it has a real UI
	-- limited to 30 seconds of CPU time, so that a hang can't outlive the tests
	local command = 'ulimit -t 30; exec "$0" "$@"'
	job = vim.fn.jobstart({ "sh", "-c", command, vim.v.progpath, "--listen", socket, "-i", "NONE", "-n" }, {
		pty = true,
		width = 120,
		height = 40,
		cwd = box,
		env = vim.tbl_extend("force", extra_env, {
			XDG_CONFIG_HOME = box .. "/config",
			XDG_DATA_HOME = box .. "/data",
			XDG_STATE_HOME = box .. "/state",
			XDG_CACHE_HOME = box .. "/cache",
			NVIM_APPNAME = "nvim",
			GIT_CONFIG_GLOBAL = "/dev/null",
			GIT_CONFIG_COUNT = "2",
			GIT_CONFIG_KEY_0 = "url.file://" .. box .. "/remotes/.insteadOf",
			GIT_CONFIG_VALUE_0 = "https://github.com/",
			GIT_CONFIG_KEY_1 = "protocol.file.allow",
			GIT_CONFIG_VALUE_1 = "always",
			TERM = "xterm-256color",
		}),
	})
	assert(
		vim.wait(10000, function()
			local ok, res = pcall(vim.fn.sockconnect, "pipe", socket, { rpc = true })
			chan = ok and res or nil
			return ok
		end, 20),
		"did not listen"
	)
	assert(
		vim.wait(10000, function()
			-- vim.pack asks before installing, and nothing but this answers meanwhile
			local mode = vim.rpcrequest(chan, "nvim_get_mode")
			if mode.blocking or mode.mode:sub(1, 1) == "r" then
				vim.fn.chansend(job, "y")
				vim.wait(100)
				return false
			end
			return lua("return vim.v.vim_did_enter == 1 and vim.fn.exists(':Cryo') == 2")
		end, 20),
		"did not start"
	)
	vim.wait(50)
	lua([[
		vim.v.errmsg = ""
		_G.notes = {}
		vim.notify = function(m) table.insert(_G.notes, m) end
		function _G.pane(name)
			local app = require("cryo.manager").current()
			return app and table.concat(vim.api.nvim_buf_get_lines(app.win.panes[name].buffer.id, 0, -1, false), "\n")
		end
	]])
end

local function pane(name) return lua("return _G.pane(...)", name or "main") or "" end

local function has(needle, haystack)
	if not haystack:find(needle, 1, true) then
		error(("%q not found in:\n%s"):format(needle, haystack), 2)
	end
end

local function hasnt(needle, haystack)
	if haystack:find(needle, 1, true) then
		error(("unexpected %q in:\n%s"):format(needle, haystack), 2)
	end
end

local function open(tab)
	lua("local m = require('cryo.manager').current(); if m then m:close() end")
	lua("vim.cmd('Cryo ' .. ...)", tab)
	vim.wait(30)
end

---Puts the cursor on the first line containing some text
local function on(needle)
	assert(lua(
		[[
		local app = require("cryo.manager").current()
		for i, l in ipairs(vim.split(_G.pane("main"), "\n")) do
			local col = l:find(..., 1, true)
			if col then
				vim.api.nvim_win_set_cursor(app.win.panes.main.win, { i, col - 1 })
				return true
			end
		end
	]],
		needle
	) == true, "no line with " .. needle)
	keys("<Ignore>")
end

---Everything notified since the last call
local function notes() return lua("local n = table.concat(_G.notes, '\\n'); _G.notes = {}; return n") end

---Waits until some Lua returns true in the other neovim
local function wait(code)
	assert(vim.wait(15000, function() return lua(code) == true end, 30), "waited too long for: " .. code)
	vim.wait(50)
end

return {
	box = box,
	env = extra_env,
	config = config,
	OPTIONS = OPTIONS,
	INIT = INIT,
	resize = function(width, height)
		vim.fn.jobresize(job, width, height)
		assert(vim.wait(2000, function() return lua("return vim.o.columns") == width end, 5))
	end,
	request = function(...) return vim.rpcrequest(chan, ...) end,
	finish = function()
		stop()
		vim.fn.delete(box, "rf")
	end,
	write = write,
	read = read,
	git = git,
	commit = commit,
	lua = lua,
	keys = keys,
	stop = stop,
	start = start,
	pane = pane,
	has = has,
	hasnt = hasnt,
	open = open,
	on = on,
	notes = notes,
	wait = wait,
	plugin = function(name) return box .. "/data/nvim/site/pack/core/opt/" .. name end,
}
