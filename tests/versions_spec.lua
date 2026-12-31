-- Pinning, builds, and what can be done to plugins without the window
local S = dofile(vim.fs.dirname(vim.fs.abspath(arg[0])) .. "/sandbox.lua")
local box, config, write, read, git, commit, lua, keys, start, pane, has, hasnt, open, on, notes, wait, plugin =
	S.box,
	S.config,
	S.write,
	S.read,
	S.git,
	S.commit,
	S.lua,
	S.keys,
	S.start,
	S.pane,
	S.has,
	S.hasnt,
	S.open,
	S.on,
	S.notes,
	S.wait,
	S.plugin

local remote = box .. "/remotes/acme/"
local function head(repo) return git(repo, "rev-parse", "HEAD") end
local function options(modules)
	write(config .. "/lua/options.lua", "return { cryo = { animate = false }, modules = {\n" .. modules .. "\n} }\n")
end
local function cryo(command) lua("vim.cmd('Cryo ' .. ...)", command) end
local IDLE = "return require('cryo.manager.pack').checking() == 0"

git(remote .. "alpha", "tag", "v1.0.0")
commit("alpha", "second")
git(remote .. "alpha", "tag", "v1.1.0")
commit("alpha", "third")
git(remote .. "alpha", "tag", "v2.0.0")
local first = head(remote .. "base")
commit("base", "second")
commit("base", "third")
commit("extra", "second")

test("versions: ranges, commits and pins are respected", function()
	options(([[
		{ "acme/alpha", version = "1.x" },
		{ "acme/base", commit = "%s" },
		{ "acme/extra", pin = true },
		"acme/pillow",
	]]):format(first))
	start()
	eq("second", read(plugin("alpha") .. "/version"))
	eq(first, head(plugin("base")))
	commit("alpha", "fourth")
	git(remote .. "alpha", "tag", "v1.2.0")
	commit("extra", "third")
	commit("pillow", "second")

	open("updates")
	keys("c")
	wait(IDLE)
	on("base")
	has("commit " .. first:sub(1, 7), pane("detail"))
	has("Up to date", pane("detail"))
	on("extra")
	has("pinned", pane())
	keys("U")
	keys("y")
	vim.wait(500)
	keys("q")
	eq("fourth", read(plugin("alpha") .. "/version"))
	eq(first, head(plugin("base")))
	eq("second", read(plugin("extra") .. "/version"))
	eq("second", read(plugin("pillow") .. "/version"))
end)

test("versions: a changed one is applied by an update, even if it's older", function()
	options('{ "acme/alpha", tag = "v1.0.0" }, "acme/base", "acme/extra", "acme/pillow"')
	start()
	cryo("check alpha")
	wait(IDLE)
	has("alpha: goes 3 commits back", notes())
	cryo("update alpha")
	wait(IDLE)
	has("alpha: goes 3 commits back", notes())
	eq("first", read(plugin("alpha") .. "/version"))
	open("log")
	has("updated from", pane())
	keys("q")
end)

test("versions: one that can't exist is reported", function()
	options('{ "acme/alpha", version = "7.x" }, { "acme/base", version = "what" }, "acme/extra", "acme/pillow"')
	start()
	cryo("check")
	wait(IDLE)
	has("alpha: no tag fits version 7.x", notes())
	has("is not a version range", lua("return vim.fn.execute('messages')"))
end)

test("updates: selecting, diffs and web pages", function()
	options('"acme/alpha", "acme/base", "acme/extra", "acme/pillow"')
	start()
	open("updates")
	keys("d")
	has("no changes to show", notes())
	keys("c")
	wait(IDLE)
	lua("vim.ui.open = function(url) _G.url = url end")
	on("base")
	keys("o")
	eq(("https://github.com/acme/base/compare/%s...%s"):format(first, head(remote .. "base")), lua("return _G.url"))
	local function floats() return lua([[return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")]]) end
	keys("d")
	vim.wait(300)
	has("+third", floats())
	has("-first", floats())
	keys("q")

	-- a single commit
	keys("<Tab>")
	keys("/second<CR>")
	lua([[
		local pane = require("cryo.manager").current().win.panes.detail
		for i, line in ipairs(pane.buffer.lines) do
			if line.item and line.item.subject == "second" then
				vim.api.nvim_win_set_cursor(pane.win, { i, 0 })
				pane:focus()
			end
		end
	]])
	keys("o")
	eq("https://github.com/acme/base/commit/" .. git(remote .. "base", "rev-parse", "HEAD~1"), lua("return _G.url"))
	keys("d")
	vim.wait(300)
	has("+second", floats())
	hasnt("third", floats())
	keys("q")

	-- only the selected ones
	open("updates")
	on("alpha")
	keys("<Space>")
	on("base")
	keys("<Space>")
	has("2 selected", pane("frame"))
	on("extra")
	keys("u")
	keys("y")
	vim.wait(500)
	eq("fourth", read(plugin("alpha") .. "/version"))
	eq("third", read(plugin("base") .. "/version"))
	eq("second", read(plugin("extra") .. "/version"))
	keys("q")
end)

test("commands: restoring the lockfile, and cleaning up", function()
	local lock = config .. "/nvim-pack-lock.json"
	local content = read(lock)
	local now = head(plugin("base"))
	has(now, content)
	write(lock, (content:gsub(now, first)))
	options('"acme/base", "acme/alpha", "acme/extra"')
	start()
	eq(now, head(plugin("base")))
	cryo("restore base")
	has("restored base", notes())
	eq(first, head(plugin("base")))
	cryo("restore base")
	has("already as in the lockfile", notes())
	cryo("restore nope")
	has("nope is not an installed plugin", notes())

	lua("vim.fn.confirm = function(text) _G.asked = text; return _G.answer or 2 end")
	cryo("clean")
	has("pillow", lua("return _G.asked"))
	hasnt("alpha", lua("return _G.asked"))
	eq(1, vim.fn.isdirectory(plugin("pillow")))
	lua("_G.answer = 1")
	cryo("clean")
	eq(0, vim.fn.isdirectory(plugin("pillow")))
	eq({ "check", "clean" }, lua("return vim.fn.getcompletion('Cryo c', 'cmdline')"))
end)

test("builds: run before loading and after updating, and failures are remembered", function()
	options([[
		"acme/base", "acme/extra", "acme/alpha",
		{
			"acme/sleepy",
			events = { "InsertEnter" },
			build = { "echo one >> built", function(p) _G.built = { p.name, _G.got and _G.got.sleepy ~= nil } end, ":let g:built = 1" },
			-- the shell steps have to be done by now
		},
		{ "acme/pillow", build = "echo two > built", setup = function()
			_G.seen = vim.fn.filereadable(vim.fn.stdpath("data") .. "/site/pack/core/opt/pillow/built")
		end },
		{ "acme/broken", setup = false, build = "echo why; exit 3" },
	]])
	start()
	wait("return vim.g.built == 1")
	eq("one\n", read(plugin("sleepy") .. "/built"))
	eq({ "sleepy", true }, lua("return _G.built"))
	eq(1, lua("return _G.seen"))

	start() -- nothing new, so nothing is built
	eq(vim.NIL, lua("return _G.built"))
	open("health")
	has("broken isn't built", pane())
	on("broken isn't")
	has("why", pane("detail"))
	keys("q")
	write(plugin("broken") .. "/fine", "")
	lua([[require("cryo.loader").modules["acme/broken"].build = "test -f fine"]])
	cryo("build")
	wait("return next(require('cryo.build').unfinished()) == nil")

	commit("sleepy", "second")
	cryo("update sleepy")
	wait("return vim.g.built == 1")
	eq("one\none\n", read(plugin("sleepy") .. "/built"))
end)

test("builds: what was updated in safe mode still has to be built", function()
	commit("sleepy", "third")
	S.env.CRYO_SAFE = "1"
	start()
	S.env.CRYO_SAFE = nil
	cryo("update sleepy")
	wait(IDLE)
	start()
	open("health")
	on("sleepy isn't built")
	has("safe mode", pane("detail"))
	keys("q")
	cryo("build")
	wait("return next(require('cryo.build').unfinished()) == nil")
	eq("one\none\none\n", read(plugin("sleepy") .. "/built"))
end)

test("builds: a failure is forgotten once there's no build anymore", function()
	options('{ "acme/base", build = "exit 1" }')
	start()
	cryo("build base")
	wait("return next(require('cryo.build').unfinished()) ~= nil")
	options('"acme/base"')
	start()
	open("health")
	hasnt("base isn't built", pane())
	keys("q")
end)

S.finish()
