local S = dofile(vim.fs.dirname(vim.fs.abspath(arg[0])) .. "/sandbox.lua")
local OPTIONS, write, box, config, read, git, commit, lua, keys, start, pane, has, hasnt, open, on =
	S.OPTIONS,
	S.write,
	S.box,
	S.config,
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
	S.on

start()

test("modules: states, filters and details", function()
	open("modules")
	has("needed by alpha", pane())
	has("waits for InsertEnter", pane())
	keys("/slee")
	hasnt("alpha", pane())
	has("sleepy", pane())
	keys("<CR>")
	has("acme/sleepy", pane("detail"))
	keys("/<Esc>")
	has("alpha", pane())
	keys("fff") -- loaded, waiting, failed
	has("broken", pane())
	hasnt("alpha", pane())
	keys("fff") -- blocked, disabled, all
end)

test("modules: loading shows what it pulls in", function()
	open("modules")
	on("sleepy")
	keys("l")
	eq(vim.NIL, lua("return _G.got.sleepy"))
	keys("y")
	eq({}, lua("return _G.got.sleepy"))
	has("by hand", pane())
	keys("q")
end)

test("modules: a failed one can be retried", function()
	open("log")
	on("oh no")
	has("broken.lua:3", pane("detail"))
	lua("package.loaded.broken.setup = function() _G.fixed = true end")
	keys("l")
	eq(true, lua("return _G.fixed"))
	open("log")
	on("oh no")
	keys("<CR>")
	has("broken/lua/broken.lua", lua("return vim.api.nvim_buf_get_name(0)"))
	eq(3, lua("return vim.fn.line('.')"))
end)

test("modules: opening the config from a window that keeps its buffer", function()
	local function windows() -- without those of the manager
		return lua([[return #vim.tbl_filter(function(win)
			return vim.api.nvim_win_get_config(win).relative == ""
		end, vim.api.nvim_tabpage_list_wins(0))]])
	end
	local function jump()
		open("modules")
		on("alpha")
		keys("o")
		has("options.lua", lua("return vim.api.nvim_buf_get_name(0)"))
	end
	lua("vim.cmd('silent! only | enew'); vim.wo.winfixbuf = true; _G.fixed_buf = vim.api.nvim_get_current_buf()")
	jump()
	eq({ 2, false }, { windows(), lua("return vim.wo.winfixbuf") })
	lua("vim.cmd('enew | wincmd j')")
	eq({ true, true }, lua("return { vim.wo.winfixbuf, vim.api.nvim_get_current_buf() == _G.fixed_buf }"))
	jump() -- now there's another window for it
	eq(2, windows())
	lua("for _, w in ipairs(vim.api.nvim_list_wins()) do vim.wo[w].winfixbuf = false end vim.cmd('only | enew')")
end)

test("events: emitting only loads, firing reaches everything", function()
	start()
	lua("vim.api.nvim_create_autocmd('InsertEnter', { callback = function() _G.fired = (_G.fired or 0) + 1 end })")
	open("events")
	on("InsertEnter")
	has("pillow", pane("detail"))
	keys("e")
	eq({}, lua("return _G.got.sleepy"))
	eq(vim.NIL, lua("return _G.fired"))
	keys("F")
	eq(vim.NIL, lua("return _G.fired"))
	keys("y")
	eq(1, lua("return _G.fired"))
end)

test("updates: checking, updating and removing", function()
	commit("alpha", "feat!: second", "return { setup = function() _G.second = true end }\n")
	local head = git(box .. "/remotes/acme/alpha", "rev-parse", "HEAD")
	local plugin = box .. "/data/nvim/site/pack/core/opt/alpha"
	local installed = git(plugin, "rev-parse", "HEAD")
	write(config .. "/lua/options.lua", OPTIONS:format("")) -- no longer uses extra

	start()
	open("updates")
	keys("c")
	assert(vim.wait(15000, function() return lua("return require('cryo.manager.pack').checking()") == 0 end, 30))
	vim.wait(50)
	has("1 new commit", pane())
	on("alpha")
	has("feat!: second", pane("detail"))
	eq(installed, git(plugin, "rev-parse", "HEAD"))
	keys("U")
	keys("y")
	vim.wait(500)
	eq(head, git(plugin, "rev-parse", "HEAD"))
	has(head, read(config .. "/nvim-pack-lock.json"))
	hasnt("1 new commit", pane())

	-- used ones are kept
	on("base")
	keys("X")
	has("base uses this", lua("return table.concat(_G.notes)"))
	eq(1, vim.fn.isdirectory(box .. "/data/nvim/site/pack/core/opt/base"))
	on("extra")
	keys("X")
	keys("y")
	eq(0, vim.fn.isdirectory(box .. "/data/nvim/site/pack/core/opt/extra"))
	hasnt("extra", pane())

	start()
	eq(true, lua("return _G.second"))
end)

test("updates: an unreachable remote is reported", function()
	vim.uv.fs_rename(box .. "/remotes/acme/base", box .. "/remotes/acme/gone")
	open("updates")
	keys("c")
	assert(vim.wait(15000, function() return lua("return require('cryo.manager.pack').checking()") == 0 end, 30))
	eq("error", lua("return require('cryo.manager.pack').states.base.status"))
	vim.uv.fs_rename(box .. "/remotes/acme/gone", box .. "/remotes/acme/base")
end)

test("a cryo plugin that can't be downloaded doesn't stop the others", function()
	write(
		config .. "/lua/options.lua",
		OPTIONS:format('gone = { "acme/nowhere", cryo = true }, plain = { "acme/plain" },')
	)
	commit("plain", "first", "return {}\n")
	start()
	has("Could not load cryo module at acme/nowhere", lua("return vim.fn.execute('messages')"))
	has("plain was added, but it has no setup()", lua("return vim.fn.execute('messages')"))
	eq(true, lua("return _G.second"))
	open("modules")
	on("gone")
	has("failed", pane("detail"))
	keys("q")
	write(config .. "/lua/options.lua", OPTIONS:format(""))
	start()
	lua("vim.pack.del({ 'plain' })")
end)

test("a plugin from another host is installed and updated", function()
	commit("elsewhere", "first")
	local src = "file://" .. box .. "/remotes/acme/elsewhere"
	write(config .. "/lua/options.lua", OPTIONS:format(('{ "%s", opts = { x = 1 } },'):format(src)))
	start()
	eq({ x = 1 }, lua("return _G.got.elsewhere"))
	commit("elsewhere", "second")
	lua("vim.cmd('Cryo update elsewhere')")
	S.wait("return require('cryo.manager.pack').checking() == 0")
	eq("second", read(S.plugin("elsewhere") .. "/version"))
	write(config .. "/lua/options.lua", OPTIONS:format(""))
	start()
	lua("vim.pack.del({ 'elsewhere' })")
end)

test("a plugin can be loaded from a folder", function()
	local dir = box .. "/my code/base.nvim"
	write(dir .. "/lua/base.lua", "return { setup = function(o) _G.mine = o end }\n")
	write(dir .. "/plugin/base.lua", "_G.sourced = true\n")
	write(dir .. "/after/plugin/base.lua", "_G.after = true\n")
	write(box .. "/other.nvim/lua/other.lua", "return { setup = function() _G.other = true end }\n")
	write(box .. "/early/lua/early.lua", "return { default_opts = { e = 1 }, setup = function(o) _G.early = o end }\n")
	write(
		config .. "/lua/options.lua",
		OPTIONS:format(([[
			base = { "acme/base", dir = "%s", opts = { x = 1 }, build = "echo hi > built" },
			{ dir = "%s/other.nvim", events = { "InsertEnter" } },
			{ "acme/early", dir = "%s/early", cryo = true },
			{ dir = "/no/such/folder" },
		]]):format(dir, box, box))
	)
	start()
	eq({ { x = 1 }, true, true, { e = 1 } }, lua("return { _G.mine, _G.sourced, _G.after, _G.early }"))
	eq(vim.NIL, lua("return _G.got and _G.got.base")) -- not the installed one
	eq(0, vim.fn.isdirectory(S.plugin("early")))
	has("/no/such/folder is not a folder", lua("return vim.fn.execute('messages')"))
	eq(vim.NIL, lua("return _G.other"))
	lua("require('cryo').load('other')")
	eq(true, lua("return _G.other"))

	lua("vim.cmd('Cryo build base')")
	S.wait("return require('cryo.manager.data') and #_G.notes > 0")
	has("built 1 plugin", S.notes())
	eq("hi\n", read(dir .. "/built"))
	eq(nil, read(S.plugin("base") .. "/built"))

	open("modules")
	on("base")
	has("code/base.nvim", pane("detail"))
	on("other")
	keys("o")
	has("other.nvim", lua("return vim.api.nvim_get_current_line()"))
	-- the installed copy is left alone
	lua("vim.cmd('Cryo update base')")
	has("so it isn't updated", S.notes())
	lua("_G.notes = {}; vim.cmd('Cryo clean')")
	has("every installed plugin is used", S.notes())
	open("updates")
	keys("c")
	S.wait("return require('cryo.manager.pack').checking() == 0")
	on("base")
	has("is loaded from", pane("detail"))
	keys("q")
	write(config .. "/lua/options.lua", OPTIONS:format(""))
end)

test("plugins that aren't installed are reported once, and odd options ignored", function()
	write(
		config .. "/lua/options.lua",
		OPTIONS:format([[
			{ "acme/nowhere", dependencies = { "acme/neither" } }, { "acme/absent", events = { "InsertEnter" } },
			"acme/base", base = "acme/pillow",
		]]):gsub("alhpa = {}", "sleepy = true")
	)
	start()
	local said = lua("return vim.fn.execute('messages')")
	has("Not installed: absent, neither, nowhere. Restart", said)
	hasnt("E919", said)
	has("the options for `sleepy` have to be a table, not a boolean", said)
	eq(true, lua("return require('cryo').is_loaded('here')"))
	lua("require('cryo.loader').emit('InsertEnter')")
	eq(true, lua("return require('cryo').is_loaded('sleepy')"))
	has("absent can't be loaded, as it isn't installed", S.notes())
	open("modules")
	has("blocked by neither", pane())
	open("health")
	has("2 modules are called base", pane())
	keys("q")
	write(config .. "/lua/options.lua", OPTIONS:format(""))
end)

test("of two plugins with the same folder, one is used", function()
	write(
		config .. "/lua/options.lua",
		OPTIONS:format(
			[[{ "acme/pillow", dependencies = { "aaa/extra" } }, "acme/extra", { "zzz/extra", cmd = "Zzz" },]]
		)
	)
	start()
	local said = lua("return vim.fn.execute('messages')")
	has("aaa/extra can't be used, as its folder would be `extra`, like that of acme/extra", said)
	hasnt("Conflicting", said)
	eq(
		{ true, false, "aaa/extra" },
		lua([[local m = require('cryo.loader').modules
			return { m['acme/extra'].loaded, m['aaa/extra'].loaded, m['acme/pillow'].blocked }]])
	)
	lua("vim.cmd('Zzz')")
	has("same folder as acme/extra", S.notes())
	write(config .. "/lua/options.lua", OPTIONS:format(""))
	start()
	lua("vim.pack.del({ 'extra' })") -- which would be offered for removal later
end)

test("updates: a plugin added by something else is used", function()
	-- like cryo itself, which init.lua adds with vim.pack
	commit("tool", "first")
	local init = read(config .. "/init.lua")
	write(config .. "/init.lua", 'vim.pack.add({ "https://github.com/acme/tool" }, { confirm = false })\n' .. init)
	start()
	open("updates")
	on("tool")
	has("vim.pack.add in your config", pane("detail"))
	keys("X")
	has("Your config uses this", lua("return table.concat(_G.notes)"))
	keys("q")
	lua("_G.notes = {}")
	lua("vim.cmd('Cryo clean')")
	has("every installed plugin is used", lua("return table.concat(_G.notes)"))
	eq(1, vim.fn.isdirectory(S.plugin("tool")))
	write(config .. "/init.lua", init)
end)

S.finish()
