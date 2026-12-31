local S = dofile(vim.fs.dirname(vim.fs.abspath(arg[0])) .. "/sandbox.lua")
local box, lua, keys, start, pane, has, hasnt, open, on =
	S.box, S.lua, S.keys, S.start, S.pane, S.has, S.hasnt, S.open, S.on

test("manager: installs what is missing, and keeps going after an error", function()
	start()
	eq({ size = 2, view = { wide = true } }, lua("return _G.got.alpha"))
	eq(1, vim.fn.isdirectory(box .. "/data/nvim/site/pack/core/opt/sleepy"))
	eq(vim.NIL, lua("return _G.got.sleepy"))
end)

test("startup view: shows failures, and goes away by itself", function()
	local function floats()
		return lua([[
			local res = {}
			for _, w in ipairs(vim.api.nvim_list_wins()) do
				if vim.api.nvim_win_get_config(w).relative ~= "" then
					table.insert(res, table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(w), 0, -1, false), "\n"))
				end
			end
			return table.concat(res, "\n---\n")
		]])
	end
	has("1 failed, see :Cryo log", floats())
	assert(vim.wait(7000, function() return not floats():find("1 failed") end, 100))
end)

test("manager: every tab opens, resizes and closes without leaving anything", function()
	start()
	local before = lua("return { #vim.api.nvim_list_wins(), #vim.api.nvim_list_bufs() }")
	for i = 1, 7 do
		lua("vim.cmd.Cryo()")
		keys(tostring(i))
		assert(#pane() > 0)
		for _, size in ipairs({ { 60, 15 }, { 12, 5 }, { 200, 60 }, { 120, 40 } }) do
			S.resize(unpack(size))
			keys("j")
		end
		keys("q")
		eq(before, lua("return { #vim.api.nvim_list_wins(), #vim.api.nvim_list_bufs() }"))
	end
	eq("", lua("return vim.v.errmsg"))
end)

test("tree: moving, folding, reversing and zooming", function()
	open("tree")
	has("alpha ─── ● base", pane())
	on("● alpha")
	has("acme/alpha", pane("detail"))
	keys("l")
	has("acme/base", pane("detail"))
	keys("h")
	has("acme/alpha", pane("detail"))
	keys("<CR>")
	has("alpha ⊕ 1", pane())
	has("acme/alpha", pane("detail"))
	keys("<CR>")
	has("alpha ─── ● base", pane())
	keys("r")
	has("base ─── ● alpha", pane())
	on("● base")
	keys("z")
	hasnt("sleepy", pane())
	keys("ur")
	has("sleepy", pane())
end)

test("tree: scrolls sideways to show the whole node", function()
	S.resize(40, 30)
	open("tree")
	on("● alpha")
	keys("l")
	local view = lua([[
		local p = require("cryo.manager").current().win.panes.main
		local cursor = vim.api.nvim_win_get_cursor(p.win)
		local line = vim.api.nvim_buf_get_lines(p.buffer.id, cursor[1] - 1, cursor[1], false)[1]
		return { vim.fn.strdisplaywidth(line) - vim.api.nvim_win_call(p.win, vim.fn.winsaveview).leftcol, p.width }
	]])
	assert(view[1] <= view[2], vim.inspect(view))
	S.resize(120, 40)
	keys("q")
end)

test("mouse: tabs, rows and double clicks", function()
	open("modules")
	local function click(name, needle, times)
		local pos = lua(
			[[
			local name, needle = ...
			local p = require("cryo.manager").current().win.panes[name]
			for i, l in ipairs(vim.api.nvim_buf_get_lines(p.buffer.id, 0, -1, false)) do
				local col = l:find(needle, 1, true)
				if col then
					local at = vim.fn.screenpos(p.win, i, col)
					return { at.row - 1, at.col - 1 }
				end
			end
		]],
			name,
			needle
		)
		for _ = 1, times or 1 do
			S.request("nvim_input_mouse", "left", "press", "", 0, pos[1], pos[2])
			S.request("nvim_input_mouse", "left", "release", "", 0, pos[1], pos[2])
		end
		keys("<Ignore>")
	end
	click("main", "sleepy")
	has("acme/sleepy", pane("detail"))
	click("frame", "Events")
	has("InsertEnter", pane())
	click("frame", "Modules")
	click("main", "alpha", 2)
	has("options.lua", lua("return vim.api.nvim_buf_get_name(0)"))
end)

test("manager: animations end up in the same place", function()
	lua("require('cryo.loader').options.cryo.animate = true")
	open("profile")
	keys("6")
	keys("3")
	vim.wait(600)
	local animated = lua(
		"local p = require('cryo.manager').current().win.panes; return { p.main.width, p.detail.width, vim.wo[p.main.win].winblend, _G.pane('main') }"
	)
	keys("q")
	lua("require('cryo.loader').options.cryo.animate = false")
	open("profile")
	eq(
		animated,
		lua(
			"local p = require('cryo.manager').current().win.panes; return { p.main.width, p.detail.width, vim.wo[p.main.win].winblend, _G.pane('main') }"
		)
	)
	-- closing while still moving
	lua("require('cryo.loader').options.cryo.animate = true")
	keys("q")
	open("modules")
	keys("6q")
	vim.wait(300)
	eq("", lua("return vim.v.errmsg"))
end)

test("keys: load what makes the mapping, and are typed again", function()
	S.write(
		S.config .. "/lua/mapper.lua",
		[[return { setup = function()
			_G.loads = (_G.loads or 0) + 1
			vim.keymap.set("n", "<leader>x", function() _G.hit = { vim.v.count, vim.v.register } end)
			vim.keymap.set("i", "<C-p>", "typed")
			vim.keymap.set("x", "<leader>y", function() _G.visual = vim.fn.mode() end)
			vim.keymap.set("o", "ax", "<Cmd>normal! viw<CR>")
			vim.keymap.set("n", "gc", "<Cmd>let g:gc = 'new'<CR>")
		end }]]
	)
	local function begin()
		S.write(
			S.config .. "/lua/options.lua",
			[[
			vim.g.mapleader = " "
			vim.keymap.set("n", "gz", "<Cmd>let g:gz = 'old'<CR>")
			return { modules = { { "mapper", keys = {
				"<leader>x", { "<C-p>", mode = "i" }, { "<leader>y", mode = "x" }, { "ax", mode = "o" }, "gz", "gn", "gc",
			} } } }]]
		)
		start()
		eq(vim.NIL, lua("return _G.loads"))
	end
	begin()
	keys('"a3 x')
	eq({ 3, "a" }, lua("return _G.hit"))
	keys(" x")
	eq({ { 0, '"' }, 1 }, lua("return { _G.hit, _G.loads }"))
	begin()
	keys("i<C-p>!<Esc>")
	eq("typed!", lua("return vim.api.nvim_get_current_line()"))
	begin()
	keys("v y<Esc>")
	eq("v", lua("return _G.visual"))
	begin()
	lua("vim.api.nvim_set_current_line('one two')")
	keys("dax")
	eq(" two", lua("return vim.api.nvim_get_current_line()"))
	begin()
	keys("gz") -- was there before, and isn't replaced
	eq({ "old", 1 }, lua("return { vim.g.gz, _G.loads }"))
	begin()
	keys("gc")
	eq("new", lua("return vim.g.gc"))
	begin()
	keys("gn") -- the plugin has no such mapping
	S.has("mapper has no mapping for gn", S.notes())
	begin()
	open("events")
	has("keys <Space>x", pane())
	on("keys <Space>x")
	keys("Fy")
	S.has("load it instead", S.notes())
	keys("q")
	begin()
	lua("vim.cmd('Cryo load mapper')")
	eq("", lua("return vim.fn.maparg('gn', 'n')"))
end)

test("keys: an operator is typed again, once anything can be loaded", function()
	S.write(
		S.config .. "/lua/textobj.lua",
		[[return { setup = function()
			vim.cmd("new")
			vim.cmd("close")
			if _G.fail then error("nope") end
			vim.keymap.set("o", "iz", function() _G.seen = vim.fn.mode(1) vim.cmd("normal! viw") end)
			vim.keymap.set("o", "W", "2w")
			vim.keymap.set("o", "Q", "w")
		end }]]
	)
	S.write(
		S.config .. "/lua/options.lua",
		[[return { modules = { { "textobj", keys = { { "iz", mode = "o" }, { "W", mode = "o" }, { "Q", mode = "o" } } } } }]]
	)
	local function begin(line)
		start()
		lua("vim.api.nvim_set_current_line(...)", line or "one two three four five")
	end
	local function line() return lua("return vim.api.nvim_get_current_line()") end
	begin()
	keys("dizx")
	eq({ "two three four five", "" }, { line(), S.notes() })
	begin()
	keys("cizne<Esc>")
	eq("ne two three four five", line())
	begin()
	keys("gUizw.")
	eq("ONE TWO three four five", line())
	begin()
	keys('"adiz')
	eq("one", lua("return vim.fn.getreg('a')"))
	begin()
	keys("2dQ")
	eq("three four five", line())
	begin()
	keys("d2Q")
	eq("three four five", line())
	begin()
	lua("vim.keymap.set('n', 'c', 'd'); vim.keymap.set('n', 'd', 'x')")
	keys("ciz")
	eq(" two three four five", line())
	begin()
	lua("function _G.op() _G.ran = true end vim.o.operatorfunc = 'v:lua.op'")
	keys("g@iz")
	eq(true, lua("return _G.ran"))
	begin()
	keys("dviz")
	eq("nov", lua("return _G.seen"))
	begin()
	lua("_G.fail = true")
	keys("diz")
	S.has("iz can't be used yet. textobj: error", S.notes())
	lua("_G.fail = false")
	keys("diz")
	eq(" two three four five", line())
end)

test("keys and commands can be used again after a failure", function()
	S.write(
		S.config .. "/lua/failing.lua",
		[[return { setup = function()
			if _G.partly then vim.api.nvim_create_user_command("Works", function() _G.partial = true end, {}) end
			if not _G.fine then error("nope") end
			vim.keymap.set("n", "gk", function() _G.k = true end)
			vim.api.nvim_create_user_command("Works", function(a) _G.works = a.args end, { nargs = 1 })
		end }]]
	)
	S.write(
		S.config .. "/lua/options.lua",
		[[
		vim.keymap.set("n", "gk", "<Cmd>let g:old = 1<CR>")
		return { modules = {
			{ "failing", keys = "gk", cmd = "Works" },
			{ "here", cmd = "Needs", dependencies = { "failing" }, setup = false },
		} }]]
	)
	start()
	keys("gk")
	S.has("gk can't be used yet. failing: error", S.notes())
	keys("gk")
	S.has("gk can't be used yet", S.notes())
	lua("vim.cmd('Works 1')")
	S.has(":Works can't be used yet", S.notes())
	eq({}, lua("return vim.fn.getcompletion('Works ', 'cmdline')"))
	lua("vim.cmd('Needs')")
	S.has(":Needs can't be used yet. failing: error, here: blocked by failing", S.notes())
	eq(vim.NIL, lua("return vim.g.old"))
	lua("_G.fine = true; vim.cmd('Works now')")
	eq("now", lua("return _G.works"))
	keys("gk")
	eq({ true }, lua("return { _G.k }"))

	-- what the plugin did make isn't replaced
	start()
	lua("_G.partly = true; vim.cmd('Works')")
	eq(true, lua("return _G.partial"))
end)

S.finish()
