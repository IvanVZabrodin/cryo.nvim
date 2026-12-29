local ui = require("cryo.ui")
local data = require("cryo.manager.data")
local info = require("cryo.manager.info")
local actions = require("cryo.manager.actions")

---@class Cryo.View.Modules : Cryo.View
local M = { id = "modules", label = "Modules" }

---@type Cryo.ModuleState?
local state

---@type string? path of the module to put the cursor on
local target

function M.enter(_, m)
	if m then
		state = nil
		target = m.path
	end
end

function M.place(app)
	local pane = app.win.panes.main
	if target then
		pane:select(target)
		target = nil
	elseif pane:current() == nil then
		vim.api.nvim_win_set_cursor(pane.win, { math.min(2, #pane.buffer.lines), 0 })
	end
end

function M.main(app, ctx)
	return ui.Table
		.new({
			rows = vim.tbl_filter(
				function(m)
					return (not state or data.state(m) == state) and (app:matches(m.name) or app:matches(m.path))
				end,
				data.modules()
			),
			id = function(m) return m.path end,
			empty = "no modules match",
			columns = {
				{ title = " ", cell = data.icon },
				{
					title = "module",
					max = 28,
					cell = function(m) return m.name end,
				},
				{
					title = "time",
					align = "right",
					cell = function(m)
						local ms = data.time(m)
						return { ms and data.ms(ms) or "–", ms and ms > 5 and "CryoUIWarn" or "CryoUIMuted" }
					end,
				},
				{ title = "why", grow = 1, cell = data.why },
			},
		})
		:render(ctx)
end

function M.info(app, m, ctx) return info.module(app, m, ctx) end

function M.status(app)
	local counts = {}
	for _, m in ipairs(data.modules()) do
		counts[data.state(m)] = (counts[data.state(m)] or 0) + 1
	end
	local function chip(label, value, hl)
		return {
			" " .. label .. " ",
			state == value and "CryoUITabActive" or hl,
			click = function()
				state = value
				app:refresh()
				app:_place()
			end,
		}
	end
	local line = { chip("all", nil, "CryoUIMuted") }
	for _, s in ipairs(data.STATES) do
		if counts[s] then
			table.insert(line, { " " })
			table.insert(line, chip(("%d %s"):format(counts[s], s), s, data.ICONS[s][2]))
		end
	end
	return line
end

function M.keys(app)
	local keys = actions.keys(app, function() return app:item() end)
	vim.list_extend(keys, {
		{ "t", function() app:switch("tree", app:item()) end, desc = "tree" },
		{
			"f",
			function()
				local order = { false, unpack(data.STATES) }
				for i, s in ipairs(order) do
					if s == (state or false) then
						state = order[i % #order + 1] or nil
						break
					end
				end
				app:refresh()
				app:_place()
			end,
			desc = "by state",
		},
		{ "<CR>", function() actions.open(app, app:item()) end },
	})
	return keys
end

return M
