-- What helps when something is wrong: health, log, profile, blocked modules
local S = dofile(vim.fs.dirname(vim.fs.abspath(arg[0])) .. "/sandbox.lua")
local OPTIONS, config, write, lua, keys, start, pane, has, hasnt, open, on =
	S.OPTIONS, S.config, S.write, S.lua, S.keys, S.start, S.pane, S.has, S.hasnt, S.open, S.on

start()

test("health: typos, unused plugins and failures", function()
	write(config .. "/lua/options.lua", OPTIONS:format(""))
	start()
	open("health")
	has("broken failed to load", pane())
	has("here has no option `widht`", pane())
	has("options.lua configures `alhpa`", pane())
	has("extra is installed, but nothing uses it", pane())
	on("widht")
	has("Did you mean `width`?", pane("detail"))
	lua("vim.cmd('checkhealth cryo')")
	has("widht", lua("return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\\n')"))
end)

test("health: conflicting options, missing programs and a module's own checks", function()
	write(
		config .. "/lua/checked.lua",
		"return { setup = function() end, health = function(add) add({ level = 'info', title = 'my own check', detail = '' }) end }\n"
	)
	write(
		config .. "/lua/options.lua",
		OPTIONS:format([[
			one = { "checked", dependencies = { { "acme/base", opts = { a = 1, b = 1, same = 1 } } } },
			two = {
				"acme/extra",
				executables = { "sh", { "no-such-a", "no-such-b" }, { "no-such-c", "sh" } },
				dependencies = { { "acme/base", opts = { a = 2, b = 2, same = 1 } } },
			},
		]]):gsub("alhpa = {}", "base = { b = 3 }")
	)
	start()
	open("health")
	has("my own check", pane())
	has("base gets two values for `a`", pane())
	hasnt("two values for `b`", pane()) -- decided at the top level
	hasnt("`same`", pane())
	has("two needs no-such-a or no-such-b", pane())
	hasnt("no-such-c", pane())
end)

test("blocked: what needs a failed module waits until that works", function()
	write(
		config .. "/lua/options.lua",
		OPTIONS:format([[
			extra = { "acme/extra", dependencies = { "broken" } },
			last = { "acme/pillow", dependencies = { "extra" } },
		]])
	)
	start()
	eq(vim.NIL, lua("return _G.got.extra"))
	open("modules")
	has("blocked by broken", pane())
	open("health")
	has("extra is blocked by broken", pane())
	has("last is blocked by broken", pane())
	lua("package.loaded.broken.setup = function() end")
	lua("vim.cmd('Cryo load broken')")
	eq({}, lua("return _G.got.extra"))
	eq({}, lua("return _G.got.pillow"))
	open("modules")
	hasnt("blocked", pane())
	keys("q")
end)

test("log: earlier sessions are kept", function()
	start()
	open("log")
	hasnt("earlier sessions", pane("frame"))
	keys("p")
	has("earlier sessions", pane("frame"))
	has("broken.lua:3", pane())
	keys("e")
	hasnt("loaded in", pane())
	on("broken.lua:3")
	has("oh no", pane("detail"))
	keys("ep")
	hasnt("earlier sessions", pane("frame"))
	keys("q")
end)

test("profile: past startups, order and timeline", function()
	open("profile")
	has("startups", pane("detail"))
	keys("s")
	keys("s")
	has("by name", pane("frame"))
	keys("v")
	has("timeline", pane("frame"))
	has("vim.pack", pane())
	on("reading specs")
	has("Requires every cryo module", pane("detail"))
	keys("<CR>") -- isn't a module
	has("timeline", pane("frame"))
	on("alpha")
	keys("t")
	eq("tree", lua("return require('cryo.manager').current().view.id"))
	keys("q")
end)

test("setup: a table works like a file with options", function()
	write(config .. "/init.lua", S.INIT .. [[
require("cryo").setup({
	cryo = { animate = false },
	modules = { here = "here" },
	here = {
		widht = 5,
	},
})
]])
	start()
	eq(5, lua("return _G.here.widht"))
	eq({ true, false }, lua("local c = require('cryo'); return { c.is_loaded('here'), c.is_loaded('nope') }"))
	open("health")
	on("widht")
	keys("<CR>")
	has("nvim/init.lua", lua("return vim.api.nvim_buf_get_name(0)"))
	has("widht = 5", lua("return vim.api.nvim_get_current_line()"))
end)

test("setup: options that can't be read are reported, and :Cryo still works", function()
	write(config .. "/init.lua", S.INIT .. 'require("cryo").setup("missing")\n')
	start()
	has("failed to load missing", lua("return vim.fn.execute('messages')"))
	open("modules")
	has("no modules match", pane())
	keys("q")
end)

S.finish()
