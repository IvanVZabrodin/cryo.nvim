local ui = require("cryo.ui")
local loader = require("cryo.loader")
local history = require("cryo.history")
local data = require("cryo.manager.data")
local info = require("cryo.manager.info")

---@class Cryo.View.Profile : Cryo.View
local M = { id = "profile", label = "Profile" }

local SORTS = {
	{ "slowest first", function(a, b) return data.time(a) > data.time(b) end },
	{ "load order", function(a, b) return a.order < b.order end },
	{ "name", function(a, b) return a.name:lower() < b.name:lower() end },
}
local sort = 1
---show when each module was loaded, rather than what it spent its time on
local timeline = false
local growth = 1
---@type { stop: fun() }?
local animation
---@type Cryo.Startup[]
local past = {}
local usual = {}
---@type { path: string?, before: number, now: number }[]
local slower = {}

function M.enter(app)
	past = history.read()
	slower = history.regressions(past)
	-- this startup is the last one in there
	usual = {}
	local times = {}
	for i = 1, #past - 1 do
		for path, ms in pairs(past[i].modules) do
			times[path] = times[path] or {}
			table.insert(times[path], ms)
		end
	end
	for path, list in pairs(times) do
		usual[path] = #list >= 3 and history.median(list) or nil
	end

	growth = 0
	animation = ui.animate.run({
		duration = 350,
		step = function(t)
			growth = t
			if app:is_open() and app.view == M then
				app.win.panes.main:draw()
			end
		end,
	})
end

function M.leave()
	if animation then
		animation.stop()
		animation = nil
	end
	growth = 1
end

---How a module compares to past startups, if that's worth mentioning
---@return Cryo.UI.Span?
local function change(m)
	local before = usual[m.path]
	local diff = before and m.at_startup and data.time(m) - before
	if not diff or math.abs(diff) < 1 or math.abs(diff) < before * 0.25 then
		return nil
	end
	return { ("%+.1f"):format(diff), diff > 0 and "CryoUIError" or "CryoUIOk" }
end

---@class Cryo.Phase
---@field phase string what happened before any module was loaded
---@field about string
---@field began integer nanoseconds
---@field took integer nanoseconds

---@return (Cryo.LoadedModule | Cryo.Phase)[] in the order they happened
local function startup_steps()
	local t = loader.timing
	local rows = {}
	for _, m in ipairs(data.modules()) do
		if m.loaded and m.at_startup then
			table.insert(rows, m)
		end
	end
	table.sort(rows, function(a, b) return a.order < b.order end)
	return vim.list_extend({
		{
			phase = "reading specs",
			about = "Requires every cryo module, and works out what needs what.",
			began = 0,
			took = t.parsed - t.start,
		},
		{
			phase = "vim.pack",
			about = "Checks that all plugins are there, and installs and builds those that aren't.",
			began = t.parsed - t.start,
			took = t.installed - t.parsed,
		},
	}, rows)
end

local function step_name(row) return row.phase or row.name end

local function main_timeline(app, ctx)
	local total = loader.timing.finish - loader.timing.start
	return ui.Table
		.new({
			rows = vim.tbl_filter(function(row) return app:matches(step_name(row)) end, startup_steps()),
			id = function(row) return row.path or row.phase end,
			empty = "nothing matches",
			columns = {
				{ max = 24, cell = function(row) return { step_name(row), row.phase and "CryoUIInfo" or nil } end },
				{
					align = "right",
					cell = function(row) return { "+" .. data.ms(row.began / 1e6), "CryoUIMuted" } end,
				},
				{ align = "right", cell = function(row) return data.ms(row.took / 1e6) end },
				{
					grow = 1,
					cell = function(row, width)
						local from = math.min(math.floor(row.began / total * width), math.max(width - 1, 0))
						local length = math.floor(row.took / total * width * growth + 0.5)
						length = math.max(1, math.min(length, width - from))
						local hl = row.phase and "CryoUIBar1" or row.took > 5e6 and "CryoUIBar2" or "CryoUIBar3"
						return { { (" "):rep(from) }, { ("█"):rep(length), hl } }
					end,
				},
			},
		})
		:render(ctx)
end

function M.main(app, ctx)
	if timeline then
		return main_timeline(app, ctx)
	end
	local rows, max = {}, 0
	for _, m in ipairs(data.modules()) do
		if m.loaded and app:matches(m.name) then
			table.insert(rows, m)
			max = math.max(max, data.time(m))
		end
	end
	table.sort(rows, SORTS[sort][2])
	return ui.Table
		.new({
			rows = rows,
			id = function(m) return m.path end,
			empty = "no loaded modules match",
			columns = {
				{ max = 24, cell = function(m) return m.name end },
				{ align = "right", cell = function(m) return data.ms(data.time(m)) end },
				{ align = "right", cell = function(m) return change(m) or "" end },
				{
					grow = 1,
					cell = function(m, width)
						local segments = {}
						for i, part in ipairs(data.PARTS) do
							segments[i] = { m.stats[part[1]] / 1e6 * growth, part[2] }
						end
						return ui.bar(segments, max, width)
					end,
				},
			},
		})
		:render(ctx)
end

function M.info(app, m, ctx)
	local w = ctx.width
	if m.phase then
		local lines = { { { " " .. m.phase .. "  ", "CryoUIHeading" }, { data.ms(m.took / 1e6) } }, {} }
		info.paragraph(lines, m.about, w)
		return lines
	end
	local lines = {
		{ { " " .. m.name .. "  ", "CryoUIHeading" }, { data.ms(data.time(m)) } },
		{},
	}
	vim.list_extend(lines, info.times(m, w))
	table.insert(lines, {})
	info.field(lines, "loaded", data.why(m), w)
	if m.at_startup and m.took / 1e6 - data.time(m) > 0.1 then
		info.field(lines, "in total", data.ms(m.took / 1e6) .. ", with the modules it loaded", w)
	end
	for _, change_ in ipairs(slower) do
		if change_.path == m.path then
			local text = ("%s in the last startups, %s before"):format(data.ms(change_.now), data.ms(change_.before))
			info.field(lines, "slower", text, w, "CryoUIWarn")
		end
	end

	local function chart(title, values, last)
		local median = history.median(values)
		vim.list_extend(lines, {
			{},
			info.heading(title),
			vim.list_extend({ { "  " } }, ui.sparkline(values, w - 4, "CryoUIBar1")),
			{ { ("  usually %s, now %s"):format(data.ms(median), data.ms(last)), "CryoUIMuted" } },
		})
	end
	local values, totals = {}, {}
	for _, startup in ipairs(past) do
		table.insert(values, startup.modules[m.path])
		table.insert(totals, startup.total)
	end
	if #values > 1 then
		chart(("Last %d startups"):format(#values), values, values[#values])
	end
	if #totals > 1 then
		chart("Whole startup", totals, totals[#totals])
	elseif #values <= 1 then
		vim.list_extend(lines, { {}, { { " Past startups will be charted here.", "CryoUIMuted" } } })
	end

	table.insert(lines, {})
	for _, part in ipairs(data.PARTS) do
		table.insert(lines, { { "  █ ", part[2] }, { part[3], "CryoUIMuted" } })
	end
	return lines
end

function M.status()
	local ms = (loader.timing.finish - loader.timing.start) / 1e6
	return {
		{ "startup ", "CryoUIMuted" },
		{ data.ms(ms), "CryoUIName" },
		{ timeline and "  timeline" or "  by " .. SORTS[sort][1], "CryoUIMuted" },
		{ #slower > 0 and ("  ▲ %d slower than before"):format(#slower) or "", "CryoUIWarn" },
	}
end

function M.keys(app)
	local function go(tab)
		return function()
			local row = app:item()
			if row and row.path then
				app:switch(tab, row)
			end
		end
	end
	return {
		{
			"s",
			function()
				sort = sort % #SORTS + 1
				timeline = false
				app:refresh()
			end,
			desc = "sort",
		},
		{
			"v",
			function()
				timeline = not timeline
				app:refresh()
				app:_place()
			end,
			desc = "timeline",
		},
		{ "<CR>", go("modules"), desc = "module" },
		{ "t", go("tree"), desc = "tree" },
	}
end

return M
