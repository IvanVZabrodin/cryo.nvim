local ui = require("cryo.ui")
local scale = ui.scale

test("scale: arithmetic", function()
	local s = scale.frac(0.5) - scale.abs(2) + 1
	eq(49, s:resolve(100))
	eq(-49, (-s):resolve(100))
	eq(98, (s * 2):resolve(100))
	eq(7, (scale.ref("a.x1") - scale.ref("a.x0")):resolve(0, function(e) return e == "a.x1" and 10 or 3 end))
end)

test("layout: any two of start, end and size", function()
	local l = ui.Layout
		.new({
			all = {},
			start = { anchor = { x0 = 2 }, size = { x = 5 } },
			stop = { anchor = { x1 = scale.frac(1) }, size = { x = 5 } },
			centred = { size = { x = 10, y = 4 } },
		})
		:compute(100, 20)
	eq({ x = 0, y = 0, width = 100, height = 20 }, l.all)
	eq({ x = 2, y = 0, width = 5, height = 20 }, l.start)
	eq({ x = 95, y = 0, width = 5, height = 20 }, l.stop)
	eq({ x = 45, y = 8, width = 10, height = 4 }, l.centred)
end)

test("layout: references, margins and changes", function()
	local l = ui.Layout.new({
		side = { size = { x = scale.frac(0.3) }, anchor = { x1 = scale.frac(1) }, margins = { left = 1 } },
		main = { anchor = { x1 = scale.ref("side.left") } },
	})
	eq(69, l:compute(100, 10).main.width)
	l:set("side", "size.x", 50)
	eq(49, l:compute(100, 10).main.width)
	l:set("side", "visible", false)
	eq(0, l:compute(100, 10).side.width)
end)

test("layout: a hidden box gives up its space", function()
	local l = ui.Layout.new({
		top = { anchor = { y0 = 0 }, size = { y = 3 }, margins = { bottom = 1 } },
		rest = { anchor = { y0 = scale.ref("top.bottom") } },
	})
	eq(4, l:compute(10, 10).rest.y)
	l:set("top", "visible", false)
	eq(0, l:compute(10, 10).rest.y)
end)

test("layout: errors are explained", function()
	local loop = ui.Layout.new({
		a = { anchor = { x0 = scale.ref("b.x0") } },
		b = { anchor = { x0 = scale.ref("a.x0") } },
	})
	assert(select(2, pcall(loop.compute, loop, 10, 10)):find("depend on each other"))
	local unknown = ui.Layout.new({ a = { anchor = { x0 = scale.ref("nope.x0") } } })
	assert(select(2, pcall(unknown.compute, unknown, 10, 10)):find("unknown edge: nope.x0"))
	assert(not pcall(ui.Layout.new, { a = { anchor = { x0 = 0, x1 = 1 }, size = { x = 1 } } }))
end)

test("line: widths, truncating and fitting", function()
	eq(4, ui.line.width({ { "日本" } }))
	eq("ab…", ui.line.str_truncate("abcdef", 3))
	eq("日…", ui.line.str_truncate("日本語", 4))
	eq({ "abc…" }, text({ ui.line.truncate({ { "abc" }, { "def" } }, 4) }))
	eq({ "ab…" }, text({ ui.line.truncate({ { "abc" }, { "def" } }, 3) }))
	eq({ "  ab" }, text({ ui.line.fit({ { "ab" } }, 4, "right") }))
	eq({ " ab " }, text({ ui.line.fit({ { "ab" } }, 4, "center") }))
end)

test("line: wrapping", function()
	eq({ "one two", "three" }, ui.line.wrap("one two three", 8))
	eq({ "abcd", "efgh", "i j" }, ui.line.wrap("abcdefghi j", 4))
	eq({ "a", "", "b" }, ui.line.wrap("a\n\nb", 4))
	eq({ "  in", "dent" }, ui.line.wrap("  in dent", 5))
end)

test("buffer: only writes what changed", function()
	local buf = ui.Buffer.new()
	local ns = vim.api.nvim_get_namespaces().CryoUI
	local writes = {}
	vim.api.nvim_buf_attach(buf.id, false, {
		on_lines = function(_, _, _, first, last, new) table.insert(writes, { first, last, new }) end,
	})
	local function lines() return vim.api.nvim_buf_get_lines(buf.id, 0, -1, false) end
	buf:set({ { { "a", "X" } }, { { "b" } }, { { "c", "Y" } } })
	writes = {}

	eq(false, buf:set({ { { "a", "X" } }, { { "b" } }, { { "c", "Y" } } }))
	eq({}, writes)
	buf:set({ { { "a", "X" } }, { { "B", "Z" } }, { { "c", "Y" } } })
	eq({ { 1, 2, 2 } }, writes)
	buf:set({ { { "a", "X" } }, { { "new", "N" } }, { { "B", "Z" } }, { { "c", "Y" } } })
	eq({ "a", "new", "B", "c" }, lines())
	buf:set({ { { "a", "X" } }, { { "c", "Y" } } })
	eq({ "a", "c" }, lines())
	local marks = vim.api.nvim_buf_get_extmarks(buf.id, ns, 0, -1, { details = true })
	eq({ { 0, "X" }, { 1, "Y" } }, vim.tbl_map(function(m) return { m[2], m[4].hl_group } end, marks))
	buf:set({})
	eq({ "" }, lines())
	buf:delete()
end)

test("buffer: random edits always match a full redraw", function()
	math.randomseed(1)
	local buf = ui.Buffer.new()
	local ns = vim.api.nvim_get_namespaces().CryoUI
	for _ = 1, 300 do
		local want, marks = {}, {}
		for row = 1, math.random(0, 6) do
			local s, hl = ("abc"):sub(1, math.random(1, 2)), ({ "X", "Y" })[math.random(2)]
			want[row] = { { s, hl } }
			marks[row] = { row - 1, hl, #s }
		end
		buf:set(want)
		eq(#want > 0 and text(want) or { "" }, vim.api.nvim_buf_get_lines(buf.id, 0, -1, false))
		eq(
			marks,
			vim.tbl_map(
				function(m) return { m[2], m[4].hl_group, m[4].end_col } end,
				vim.api.nvim_buf_get_extmarks(buf.id, ns, 0, -1, { details = true })
			)
		)
	end
	buf:delete()
end)

test("buffer: finds what is under the cursor", function()
	local buf = ui.Buffer.new()
	buf:set({ { { "ab", item = 1 }, { "cd" }, item = 2, id = "x" } })
	eq(1, (select(2, buf:at(1, 1))))
	eq(2, (select(2, buf:at(1, 2))))
	eq(2, (select(2, buf:at(1, 99))))
	eq(1, buf:find("x"))
	buf:delete()
end)

test("flex: rows and columns", function()
	local a, b = ui.Text.new({ "aa\naa" }), ui.Text.new({ "b" })
	eq(
		{ "aa b ", "aa   " },
		text(ui.Flex.new({ gap = 1, items = { { a }, { b, grow = 1 } } }):render({ width = 5, height = 2 }))
	)
	eq(
		{ "aa", "aa", "", "b" },
		text(ui.Flex.new({ direction = "column", gap = 1, items = { { a }, { b } } }):render({ width = 5, height = 9 }))
	)
	local thirds = ui.Flex
		.new({ items = { { b, grow = 1 }, { b, grow = 1 }, { b, grow = 1 } } })
		:render({ width = 11, height = 1 })
	eq(11, ui.line.width(thirds[1]))
end)

test("table: aligned columns that never overflow", function()
	local t = ui.Table.new({
		columns = {
			{ title = "name", cell = function(r) return r[1] end },
			{ title = "n", align = "right", cell = function(r) return { tostring(r[2]), "Number" } end },
			{ title = "why", grow = 1, cell = function(r) return r[3] end },
		},
		rows = { { "a", 1, "short" }, { "bcdefg", 100, "something rather long" } },
	})
	local lines = t:render({ width = 24, height = 5 })
	eq({
		" name      n  why       ",
		" a         1  short     ",
		" bcdefg  100  something…",
	}, text(lines))
	eq("bcdefg", lines[3].item[1])
	for width = 1, 40 do
		for _, line in ipairs(t:render({ width = width, height = 5 })) do
			assert(ui.line.width(line) <= math.max(width, 1) or line.item == nil, "too wide at " .. width)
		end
	end
end)

test("bar: exact, and never wider than asked", function()
	local function bar(...) return text({ ui.bar(...) })[1] end
	eq("████", bar({ { 1, "A" } }, 1, 4))
	eq("██", bar({ { 1, "A" } }, 2, 4))
	eq("▌", bar({ { 1, "A" } }, 8, 4))
	eq("▏", bar({ { 0.0001, "A" } }, 1, 4))
	eq("", bar({ { 0, "A" } }, 1, 4))
	math.randomseed(2)
	for _ = 1, 500 do
		local segments = { { math.random(), "A" }, { math.random(), "B" }, { math.random(), "C" } }
		assert(ui.line.width(ui.bar(segments, 1.5, 20)) <= 20)
	end
	eq({ "▄█" }, text({ ui.sparkline({ 9, 1, 2 }, 2) }))
end)

local function node(name, children) return { label = { { name } }, key = name, children = children } end

test("tree: is drawn as a diagram", function()
	local tree = ui.Tree.new({ root = node("root", { node("a"), node("b"), node("c", { node("d"), node("e") }) }) })
	eq({
		"       ╭─ a",
		" root ─┼─ b",
		"       ╰─ c ─┬─ d",
		"             ╰─ e",
	}, text(tree:render()))
	eq({ " root ─── only" }, text(ui.Tree.new({ root = node("root", { node("only") }) }):render()))
	tree.collapsed.c = true
	assert(table.concat(text(tree:render()), "\n"):find("c ⊕ 2"))
end)

test("window: opens, resizes and cleans up after itself", function()
	local wins, bufs = #vim.api.nvim_list_wins(), #vim.api.nvim_list_bufs()
	local start = vim.api.nvim_get_current_win()
	local closed = 0
	local w = ui.Window
		.new({
			size = { x = scale.frac(0.5), y = 10 },
			layout = {
				main = { anchor = { x1 = scale.ref("side.left") } },
				side = { anchor = { x1 = scale.frac(1) }, size = { x = 10 } },
			},
			panes = { main = { border = "rounded", title = " t " }, side = { focusable = false } },
			focus = "main",
			on_close = function() closed = closed + 1 end,
		})
		:open()
	eq(48, w.panes.main.width)
	eq(8, w.panes.main.height)
	eq(w.panes.main.win, vim.api.nvim_get_current_win())
	vim.o.columns = 80
	w:resize()
	eq(28, w.panes.main.width)
	vim.o.columns = 120
	w:close()
	w:close()
	eq(1, closed)
	eq(start, vim.api.nvim_get_current_win())
	eq({ wins, bufs }, { #vim.api.nvim_list_wins(), #vim.api.nvim_list_bufs() })
end)

test("window: closing one pane, or the parent, closes everything", function()
	local wins = #vim.api.nvim_list_wins()
	local opts = { layout = { a = {}, b = {} }, panes = {}, focus = "a" }
	local parent = ui.Window.new(opts):open()
	local child = ui.Window.new(vim.tbl_extend("force", opts, { parent = parent })):open()
	vim.api.nvim_win_close(parent.panes.b.win, true)
	vim.wait(200, function() return not child:is_open() end)
	eq({ false, false, wins }, { parent:is_open(), child:is_open(), #vim.api.nvim_list_wins() })
end)

test("window: survives an editor too small for its layout", function()
	vim.o.columns, vim.o.lines = 14, 5
	local w = ui.Window
		.new({
			layout = { a = { size = { x = 40 } }, b = { anchor = { x0 = scale.ref("a.right") } } },
			panes = { a = { border = "single" }, b = { border = "single" } },
			focus = "a",
		})
		:open()
	w:close()
	vim.o.columns, vim.o.lines = 120, 40
end)

test("pane: keeps the cursor on the same line id", function()
	local w = ui.Window.new({ layout = { main = {} }, panes = { main = {} }, focus = "main" }):open()
	local pane = w.panes.main
	local function lines(...)
		return vim.tbl_map(function(s) return { { s }, id = s, item = s } end, { ... })
	end
	pane:draw(lines("a", "b", "c"))
	pane:select("b")
	pane:draw(lines("x", "y", "a", "b"))
	eq("b", pane:current())
	w:close()
end)

test("pane: view keys can be swapped", function()
	local w = ui.Window.new({ layout = { main = {} }, panes = { main = {} }, focus = "main" }):open()
	local hits = {}
	w.panes.main:set_keys({ { "x", function() table.insert(hits, "old") end } })
	w.panes.main:set_keys({ { "z", function() table.insert(hits, "new") end } })
	vim.api.nvim_feedkeys("xz", "x", false)
	eq({ "new" }, hits)
	w:close()
end)

test("input: reports its text without the prompt", function()
	local seen
	local w = ui.Window
		.new({
			layout = { i = {} },
			panes = { i = { input = { prompt = "/ ", on_change = function(t) seen = t end } } },
		})
		:open()
	w.panes.i:set_text("hello")
	eq("hello", w.panes.i:text())
	vim.api.nvim_exec_autocmds("TextChanged", { buffer = w.panes.i.buffer.id })
	eq("hello", seen)
	eq(false, vim.bo[w.panes.i.buffer.id].modified)
	w:close()
end)

test("dialog: confirm runs only the chosen action", function()
	local got = {}
	ui.dialog.confirm({
		text = "sure?",
		choices = {
			{ "y", "yes", function() table.insert(got, "y") end },
			{ "n", "no", function() table.insert(got, "n") end },
		},
	})
	vim.api.nvim_feedkeys("y", "x", false)
	eq({ "y" }, got)
	ui.dialog.confirm({ text = "sure?", choices = { { "y", "yes", function() table.insert(got, "again") end } } })
	vim.api.nvim_feedkeys("q", "x", false)
	eq({ "y" }, got)
	eq(1, #vim.api.nvim_list_wins())
end)

test("dialog: edit can reject its text", function()
	local notify, notes, saved = vim.notify, {}, nil
	vim.notify = function(m) table.insert(notes, m) end
	local w = ui.dialog.edit({
		text = "bad",
		on_submit = function(t)
			if t == "bad" then
				return "no good"
			end
			saved = t
		end,
	})
	local enter = vim.keycode("<CR>")
	vim.api.nvim_feedkeys(enter, "x", false)
	eq({ true, { "no good" } }, { w:is_open(), notes })
	vim.api.nvim_buf_set_lines(0, 0, -1, false, { "fine" })
	vim.api.nvim_feedkeys(enter, "x", false)
	eq({ false, "fine" }, { w:is_open(), saved })
	vim.notify = notify
end)

test("animate: ends exactly at 1 when disabled", function()
	local steps, done = {}, false
	ui.animate.run({ step = function(t) table.insert(steps, t) end, done = function() done = true end })
	eq({ { 1 }, true }, { steps, done })
end)

test("docs: the examples work", function()
	local root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))
	local text = table.concat(vim.fn.readfile(root .. "/doc/cryo-ui.txt"), "\n")
	local examples = 0
	for code in text:gmatch(">lua\n(.-)\n<") do
		-- a few are only fragments
		if code:find("win:open()", 1, true) then
			examples = examples + 1
			assert(loadstring(code))()
			local win = vim.api.nvim_get_current_win()
			eq("editor", vim.api.nvim_win_get_config(win).relative)
			eq({ " • apple", " • pear", " • plum" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
			vim.cmd("normal q")
			eq(false, vim.api.nvim_win_is_valid(win))
		end
	end
	eq(1, examples)
end)

test("docs: every export is mentioned", function()
	local root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))
	local text = table.concat(vim.fn.readfile(root .. "/doc/cryo-ui.txt"), "\n")
	for name in pairs(ui) do
		-- these two are used through windows
		if name ~= "Buffer" and name ~= "Layout" then
			assert(text:find("ui." .. name, 1, true), name)
		end
	end
	for name in pairs(require("cryo.ui.highlight").groups) do
		assert(text:find(name, 1, true), name)
	end
end)
