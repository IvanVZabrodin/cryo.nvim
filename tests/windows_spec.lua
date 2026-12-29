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

S.finish()
