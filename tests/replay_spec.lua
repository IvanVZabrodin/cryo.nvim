-- Modules get the event they were loaded on
local loader = require("cryo.loader")
local history = require("cryo.history")
local parse = require("cryo.parse")
local spec = require("cryo.spec")

local got = {}
local function note(name)
	return function(ev) table.insert(got, { name, ev.event, ev.match and vim.fs.basename(ev.match), ev.buf }) end
end
local au = vim.api.nvim_create_autocmd

test("autocommands added while an event happens still get it, once", function()
	local group = vim.api.nvim_create_augroup("OldGroup", { clear = true })
	au("BufReadPost", { group = group, callback = note("old") })
	package.preload["r.plugin"] = function()
		return {
			setup = function()
				local new = vim.api.nvim_create_augroup("NewGroup", { clear = true })
				au("BufReadPost", { group = new, callback = note("grouped") })
				au("BufReadPost", { group = new, pattern = "*.other", callback = note("wrong pattern") })
				au("BufReadPost", { callback = note("no group") })
				au("BufReadPost", { pattern = "*.txt", once = true, callback = note("once") })
				au("BufReadPost", { pattern = "*.other", callback = note("wrong pattern") })
				au("BufReadPost", { group = group, callback = note("in old group") })
				vim.cmd("autocmd BufReadPost *.txt let g:from_vim = get(g:, 'from_vim', 0) + 1")
				au("User", { pattern = "Ping", callback = note("ping") })
			end,
		}
	end
	loader.discover({ { "r.plugin", events = { "BufReadPost" } } })
	loader.setup({})

	local file = vim.fn.tempname() .. ".txt"
	vim.fn.writefile({ "x" }, file)
	vim.cmd.edit(file)
	local buf, name = vim.api.nvim_get_current_buf(), vim.fs.basename(file)
	table.sort(got, function(a, b) return a[1] < b[1] end)
	eq({
		{ "grouped", "BufReadPost", name, buf },
		{ "in old group", "BufReadPost", name, buf },
		{ "no group", "BufReadPost", name, buf },
		{ "old", "BufReadPost", name, buf },
		{ "once", "BufReadPost", name, buf },
	}, got)
	eq(1, vim.g.from_vim)

	got = {}
	vim.cmd.edit()
	eq(4, #got) -- all but the one that ran once
	eq(2, vim.g.from_vim)
end)

test("filetypes and user events are repeated too", function()
	package.preload["r.ft"] = function()
		return { setup = function() au("FileType", { pattern = { "abc", "def" }, callback = note("ft") }) end }
	end
	package.preload["r.user"] = function()
		return {
			setup = function()
				local group = vim.api.nvim_create_augroup("UserGroup", {})
				au("User", { group = group, pattern = "Ping", callback = function(ev) table.insert(got, ev.data) end })
			end,
		}
	end
	loader.discover({ { "r.ft", events = { { "ft", "abc" } } }, { "r.user", events = { "User Ping" } } })
	loader.setup({})
	got = {}
	vim.bo.filetype = "abc"
	eq({ "ft", "FileType", "abc", vim.api.nvim_get_current_buf() }, got[1])
	got = {}
	vim.api.nvim_exec_autocmds("User", { pattern = "Ping", data = { 1 } })
	eq({ { 1 } }, vim.tbl_filter(function(x) return #x == 1 end, got))
end)

test("the most exact version wins, and different ones are reported", function()
	eq("abc", (spec.version({ branch = "dev", tag = "v1", commit = "abc" })))
	eq(true, spec.version({ version = "1.x" }):has("1.5.0"))
	eq(nil, (spec.version({})))
	assert(select(3, spec.version({ version = "what" })))
	local notify, messages = vim.notify, {}
	vim.notify = function(m) table.insert(messages, m) end -- luacheck: ignore
	local mods = parse.parse({
		{ "acme/one", tag = "v1" },
		{ "acme/two", dependencies = { { "acme/one", tag = "v2" }, { "acme/three", tag = "v3" } } },
		{ "acme/three", pin = true },
	})
	vim.notify = notify -- luacheck: ignore
	eq(1, #messages)
	eq({ "v3", true, "tag v3" }, { mods["acme/three"].version, mods["acme/three"].pin, mods["acme/three"].follows })
end)

test("a slowdown is noticed, but not a single slow start", function()
	local function startups(times)
		return vim.tbl_map(function(ms) return { total = ms * 10, modules = { a = ms, b = 1 } } end, times)
	end
	eq({}, history.regressions(startups({ 5, 5, 5, 5, 5, 5, 5, 50 })))
	eq({}, history.regressions(startups({ 5, 50, 50 })))
	eq(
		{ { before = 50, now = 100 }, { path = "a", before = 5, now = 10 } },
		history.regressions(startups({ 5, 5, 5, 5, 5, 10, 10, 10 }))
	)
end)
