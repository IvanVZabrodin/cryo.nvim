-- How module specs are merged, and in which order modules are loaded
local parse = require("cryo.parse")
local spec = require("cryo.spec")
local Graph = require("cryo.graph")

---Makes Lua modules available to `require`
local function provide(modules)
	for name, module in pairs(modules) do
		package.loaded[name] = nil
		package.preload[name] = function() return module end
	end
end

---Runs `fn` and returns the notifications it caused
local function notifications(fn)
	local notify, messages = vim.notify, {}
	vim.notify = function(message) table.insert(messages, message) end -- luacheck: ignore
	local ok, err = pcall(fn)
	vim.notify = notify -- luacheck: ignore
	assert(ok, err)
	return messages
end

---What a module waits for, as shown in `:Cryo`
local function ids(m)
	return vim.tbl_map(function(trigger) return trigger.id end, m.events)
end

test("a module mentioned twice gets the options of both", function()
	local mods = parse.parse({
		one = { "acme/one.nvim", opts = { a = 1, sub = { x = 1 } } },
		two = { "acme/two", dependencies = { { "one", opts = { b = 2, sub = { y = 2 } } } } },
	})
	eq({ a = 1, b = 2, sub = { x = 1, y = 2 } }, mods["acme/one.nvim"].opts)
	eq({ "acme/one.nvim" }, mods["acme/two"].dependencies)
end)

test("a plugin is also known without its user and .nvim", function()
	local mods, _, names = parse.parse({ { "acme/thing.nvim" } })
	eq("thing", mods["acme/thing.nvim"].name)
	eq("acme/thing.nvim", spec.resolve("thing", names))
	eq({ "thing", "thing.nvim" }, mods["acme/thing.nvim"].modnames)
end)

test("what one mention says isn't undone by another", function()
	for _, order in ipairs({ { 1, 2 }, { 2, 1 } }) do
		local mentions = {
			{ "acme/one", setup = false, modname = "uno" },
			{ "acme/two", dependencies = { "acme/one" } },
		}
		local one = parse.parse({ mentions[order[1]], mentions[order[2]] })["acme/one"]
		eq({ false, "uno" }, { one.setup, one.modnames })
	end
	local setup = function() end
	local mods = parse.parse({
		{ "acme/one", setup = false },
		{ "acme/two", dependencies = { { "acme/one", setup = setup } } },
	})
	eq(setup, mods["acme/one"].setup)
end)

test("names that lead to each other end somewhere", function()
	eq("here", spec.resolve("here", { here = "here" }))
	eq("a", spec.resolve("a", { a = "b", b = "a" }))
end)

test("what is only nested or waits for events is lazy", function()
	local mods = parse.parse({
		{ "acme/top", dependencies = { "acme/nested" } },
		{ "acme/waits", events = { "InsertEnter" } },
		{ "acme/eager", events = { "InsertEnter" }, lazy = false },
	})
	eq(false, mods["acme/top"].lazy)
	eq(true, mods["acme/nested"].lazy)
	eq(true, mods["acme/waits"].lazy)
	eq(false, mods["acme/eager"].lazy)
end)

test("a disabled module and its dependencies aren't installed", function()
	local mods, remotes = parse.parse({ { "acme/off", enabled = false, dependencies = { "acme/dep" } } })
	eq(false, mods["acme/off"].enabled)
	eq(nil, mods["acme/dep"])
	eq({}, remotes)
end)

test("plugins can come from anywhere", function()
	local mods, remotes, names = parse.parse({
		{ "https://codeberg.org/acme/thing.nvim.git" },
		{ "git@gitlab.com:acme/private.nvim" },
		{ "https://github.com/acme/one.git/", opts = { a = 1 } },
		{ "acme/one", opts = { b = 2 } },
	})
	local thing = mods["https://codeberg.org/acme/thing.nvim.git"]
	eq({ "thing", { "thing", "thing.nvim" } }, { thing.name, thing.modnames })
	eq(true, thing.refs["https://codeberg.org/acme/thing.nvim.git"])
	eq("git@gitlab.com:acme/private.nvim", spec.resolve("private", names))
	eq({ a = 1, b = 2 }, mods["acme/one"].opts)
	table.sort(remotes)
	eq({ "acme/one", "git@gitlab.com:acme/private.nvim", "https://codeberg.org/acme/thing.nvim.git" }, remotes)
	eq("https://codeberg.org/acme/thing.nvim.git", spec.pack_spec(thing.path).src)
end)

test("web pages are found for each host", function()
	local pack = require("cryo.manager.pack")
	local function url(src, commit) return pack.url({ name = "none", src = src }, commit) end
	local commit = { hash = "abc" }
	eq("https://github.com/a/b/commit/abc", url("https://github.com/a/b.git", commit))
	eq("https://gitlab.com/a/c/b/-/commit/abc", url("git@gitlab.com:a/c/b.git", commit))
	eq("https://gitlab.com/a/b", url("https://gitlab.com/a/b"))
	eq("https://codeberg.org/a/b/commit/abc", url("ssh://git@codeberg.org:22/a/b", commit))
	eq("https://git.example.org/a/b", url("ssh://git@git.example.org/a/b", commit))
end)

test("a branch can be given in both ways", function()
	local mods = parse.parse({
		{ "acme/one", branch = "dev" },
		{ path = { "acme/two", branch = "next" } },
	})
	eq("dev", mods["acme/one"].version)
	eq("next", mods["acme/two"].version)
	eq({ src = "https://github.com/acme/one", version = "dev" }, spec.pack_spec("acme/one", "dev"))
end)

test("a cryo module brings its defaults, dependencies and confmerge", function()
	provide({
		["my.mod"] = {
			default_opts = { list = { 1 } },
			dependencies = { "my.dep" },
			confmerge = function(a, b) return { list = vim.list_extend(a.list or {}, b.list or {}) } end,
		},
		["my.dep"] = {},
	})
	local mods = parse.parse({ mine = { "my.mod", opts = { list = { 2 } } } }, { by = "init.lua" })
	eq({ list = { 1, 2 } }, mods["my.mod"].opts)
	eq({ "my.dep" }, mods["my.mod"].dependencies)
	eq(true, mods["my.dep"].lazy)
	eq({ "default", "init.lua" }, vim.tbl_map(function(s) return s.by end, mods["my.mod"].sources))
end)

test("a missing module is reported, unless it's forgiven", function()
	local mods
	local messages = notifications(
		function() mods = parse.parse({ { "no.such" }, { "not.there", forgive = true } }) end
	)
	eq(1, #messages)
	assert(messages[1]:find("no.such", 1, true), messages[1])
	eq("module not found", mods["no.such"].error)
	eq(nil, mods["not.there"].error)
end)

test("a mistake in one spec only affects that one", function()
	local mods
	local messages = notifications(
		function()
			mods = parse.parse({
				{ "acme/fine", events = "InsertEnter", dependencies = "acme/dep", executables = "git" },
				{ "acme/bad", opts = "what", priority = "high" },
				{ "acme/events", events = { "telescope", "BufReadPre,BufNewFile", { "aucmd", "InsertEntr" }, 5 } },
				false,
				{ path = 3 },
			})
		end
	)
	local fine = mods["acme/fine"]
	eq({ { "InsertEnter" }, { "acme/dep" }, { "git" } }, { ids(fine), fine.dependencies, fine.executables })
	eq({ {}, 0 }, { mods["acme/bad"].opts, mods["acme/bad"].priority })
	eq({}, mods["acme/events"].events)
	eq(5, #messages)
end)

test("dependors only add to modules that are there", function()
	provide({ ["d.late"] = { dependencies = { "acme/late" } } })
	local mods, remotes
	local messages = notifications(function()
		mods, remotes = parse.parse({
			{
				"acme/one",
				dependors = {
					{ "two", opts = { a = 1 } },
					{ "acme/absent", dependencies = { "acme/more" } },
					"no.such",
					{ "acme/late", opts = { b = 2 } },
				},
			},
			{ "acme/two" },
			"d.late",
		})
	end)
	eq({}, messages)
	table.sort(remotes)
	eq({ "acme/late", "acme/one", "acme/two" }, remotes)
	eq({ { a = 1 }, { b = 2 } }, { mods["acme/two"].opts, mods["acme/late"].opts })
	table.sort(mods["acme/one"].dependors)
	eq({ "acme/late", "acme/two" }, mods["acme/one"].dependors)
end)

test("nested modules can have names, and be mentioned by them", function()
	local mods
	local messages = notifications(
		function()
			mods = parse.parse({
				{ "acme/top", dependencies = { base = { "acme/base" } }, submodules = { sub = "acme/sub" } },
				{ "acme/other", dependencies = { { "base", pin = true, tag = "v1", dir = "/tmp" } } },
				{ "acme/third", dependencies = { { "acme/base", tag = "v2" } } },
			})
		end
	)
	eq({ { "acme/base" }, { "acme/sub" } }, { mods["acme/top"].dependencies, mods["acme/top"].submodules })
	local base = mods["acme/base"]
	eq({ true, "/tmp", nil }, { base.pin, base.dir, mods["base"] })
	assert(base.version == "v1" or base.version == "v2")
	eq(1, #messages)
	assert(messages[1]:find("acme/base is given two values for `tag`", 1, true), messages[1])
end)

test("a spec without a path is reported", function()
	local messages = notifications(function() parse.parse({ { opts = {} } }) end)
	assert(#messages == 1 and messages[1]:find("missing path", 1, true), vim.inspect(messages))
end)

test("dependencies are loaded first, then by priority", function()
	local graph = Graph.new()
	graph:add_node("app", { "lib" }, {}, 0)
	graph:add_node("lib", {}, { "plugin" }, 0)
	graph:add_node("theme", {}, {}, 100)
	eq("theme", graph:filter(true)[1])
	eq({ "lib", "app" }, graph:filter({ "app" }))
	eq({ "lib", "plugin" }, graph:filter({ "plugin" }))
	eq({}, graph.cycles)
end)

test("a cycle is reported and everything in it still loads", function()
	local graph = Graph.new()
	graph:add_node("a", { "b" })
	graph:add_node("b", { "a" })
	graph:add_node("c", { "a" })
	eq(3, #graph:filter(true))
	eq(1, #graph.cycles)
end)

test("events are written in one way", function()
	local mods
	local messages = notifications(
		function()
			mods = parse.parse({
				{ "acme/dap" },
				{
					"acme/waits",
					events = {
						"InsertEnter",
						"User Foo",
						"dap",
						{ "ft", { "c", "cpp" } },
						{ "cmd", "Run" },
						{ "onload", "dap" },
						{ "nope", "x" },
					},
				},
			})
		end
	)
	eq({
		"InsertEnter",
		"User Foo",
		"after acme/dap",
		"FileType c",
		"FileType cpp",
		":Run",
		"after acme/dap",
	}, ids(mods["acme/waits"]))
	eq(1, #messages)
end)

test("each kind of trigger has a field", function()
	vim.g.mapleader = " "
	local mods
	local messages = notifications(
		function()
			mods = parse.parse({
				{ "acme/dap" },
				{
					"acme/new",
					cmd = "Glance",
					ft = { "c", "cpp" },
					after = "dap",
					keys = { "<leader>x", { "<C-p>", mode = { "i", "x" } } },
				},
				{ "acme/one", keys = { "gc", mode = "o" } },
				{ "acme/bad", cmd = "lower", ft = "", keys = { { "a", "b" }, { "c", mode = "q" } } },
				{ "acme/old", events = { "InsertEnter", { "cmd", { "Foo", "Bar" } }, { "ft", "c" }, "dap" } },
			})
		end
	)
	eq({
		":Glance",
		"FileType c",
		"FileType cpp",
		"keys <Space>x",
		"keys <C-P> (i)",
		"keys <C-P> (x)",
		"after acme/dap",
	}, ids(mods["acme/new"]))
	eq({ "keys gc (o)" }, ids(mods["acme/one"]))
	eq({ {}, {} }, { mods["acme/new"].old_events, ids(mods["acme/bad"]) })
	eq(1, #messages)
	eq({ cmd = { "Foo", "Bar" }, ft = { "c" }, after = { "dap" } }, mods["acme/old"].old_events)
end)

test("unknown events are reported with what was probably meant", function()
	local mods
	local messages = notifications(
		function()
			mods = parse.parse({
				{ "acme/typo", events = { "InsertEntr" } },
				{
					"acme/old",
					events = { "InsertEnter", "GlanceTwo", "GlanceOne", { "BufReedPost", pattern = "*.md" } },
				},
			})
		end
	)
	table.sort(messages)
	eq({
		"old: there is no event `BufReedPost`, did you mean `BufReadPost`?\n"
			.. '`events` has no such events. If these are commands, write `cmd = { "GlanceOne", "GlanceTwo" }`',
		"typo: there is no event `InsertEntr`, did you mean `InsertEnter`?",
	}, messages)
	eq({ false, true }, { mods["acme/typo"].lazy, mods["acme/old"].lazy })
	eq({ "InsertEnter" }, ids(mods["acme/old"]))
end)

test("waiting for a module that doesn't exist is reported", function()
	local mods
	local messages = notifications(
		function()
			mods = parse.parse({
				"acme/sleepy",
				{ "acme/typo", after = "sleepi" },
				{ "acme/other", events = { { "onload", "nothere" } } },
				{ "acme/fine", after = { "sleepy", "acme/off" } },
				{ "acme/off", enabled = false },
			})
		end
	)
	table.sort(messages)
	eq({
		"other: it waits for `nothere`, but there's no such module",
		"typo: it waits for `sleepi`, but there's no such module, did you mean `sleepy`?",
	}, messages)
	eq({ true, nil }, { mods["acme/typo"].lazy, mods["acme/fine"].waits_in_vain })
end)

test("a condition keeps a module waiting", function()
	local loader = require("cryo.loader")
	local allowed, asked, got = false, 0, 0
	local function when(ev)
		asked = asked + 1
		eq("CondTest", ev.match)
		return allowed
	end
	provide({ ["w.one"] = {}, ["w.two"] = {}, ["w.bad"] = {} })
	local function setup()
		vim.api.nvim_create_autocmd("User", { pattern = "CondTest", callback = function() got = got + 1 end })
	end
	loader.discover({
		{ "w.one", events = { "User", pattern = "CondTest", when = when }, setup = setup },
		{ "w.two", events = { { "User CondTest", when = when } }, setup = false },
		{ "w.bad", events = { { "User CondTest", when = function() error("bad condition") end } }, setup = false },
	})
	loader.setup({})
	local messages = notifications(function()
		vim.cmd("doautocmd User CondTest")
		vim.cmd("doautocmd User CondTest")
		eq({ 2, false }, { asked, loader.is_loaded("w.one") })
		allowed = true
		vim.cmd("doautocmd User CondTest")
		eq({ 3, true, true, 1 }, { asked, loader.is_loaded("w.one"), loader.is_loaded("w.two"), got })
		vim.cmd("doautocmd User CondTest")
	end)
	eq({ 3, 2, false }, { asked, got, loader.is_loaded("w.bad") })
	eq(1, #vim.tbl_filter(function(m) return m:find("bad condition", 1, true) ~= nil end, messages))
end)

test("a Lua module that isn't a cryo module isn't required early", function()
	package.preload["plain"] = function() error("required") end
	local mods = parse.parse({ { "plain", cryo = false } })
	eq(true, mods["plain"].enabled)
	eq({ "plain", "plain" }, mods["plain"].modnames)
end)

test("commands, filetypes and other modules load what waits for them", function()
	local loader = require("cryo.loader")
	local order = {}
	local function waits(name, fields)
		return vim.tbl_extend("error", { name, setup = function() table.insert(order, name) end }, fields)
	end
	provide({ ["t.cmd"] = {}, ["t.after"] = {}, ["t.ft"] = {} })
	local specs = {
		waits("t.cmd", { cmd = { "TestRun", "TestOther" } }),
		waits("t.after", { events = { "t.cmd" } }),
		waits("t.ft", { events = { { "ft", "testft" } } }),
	}
	local got
	specs[1].setup = function()
		table.insert(order, "t.cmd")
		eq(0, vim.fn.exists(":TestRun"))
		eq(0, vim.fn.exists(":TestOther"))
		vim.api.nvim_create_user_command("TestRun", function(a) got = a end, { nargs = "?", bang = true, range = true })
	end
	loader.discover(specs)
	loader.setup({})
	eq({}, order)

	vim.cmd("1TestRun! one two")
	eq({ "t.cmd", "t.after" }, order)
	eq({ "one two", true, 1 }, { got.args, got.bang, got.line1 })

	loader.discover({
		{
			"t.cmd",
			cmd = "TestBar",
			setup = function()
				vim.api.nvim_create_user_command(
					"TestBar",
					function(a) got = a end,
					{ nargs = "*", bar = true, range = true }
				)
			end,
		},
	})
	loader.setup({})
	vim.cmd("1TestBar one two | let g:after_bar = 1")
	eq({ "one two", 1, 1 }, { got.args, got.line1, vim.g.after_bar })
	loader.discover(specs)
	loader.setup({})

	vim.bo.filetype = "testft"
	eq({ "t.cmd", "t.after", "t.ft" }, order)
end)
