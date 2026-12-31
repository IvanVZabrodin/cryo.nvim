local loader = require("cryo.loader")
local data = require("cryo.manager.data")
local info = require("cryo.manager.info")
local triggers = require("cryo.triggers")
local ui = require("cryo.ui")

---@class Cryo.View.Events : Cryo.View
local M = { id = "events", label = "Events" }

---@class Cryo.EventItem
---@field trigger Cryo.Trigger
---@field m Cryo.LoadedModule? nil for the event's own line

---@return table<string, { trigger: Cryo.Trigger, modules: Cryo.LoadedModule[] }> by the trigger's id
local function by_event()
	local res = {}
	for _, m in ipairs(data.modules()) do
		for _, trigger in ipairs(m.events) do
			res[trigger.id] = res[trigger.id] or { trigger = trigger, modules = {} }
			local modules = res[trigger.id].modules
			if modules[#modules] ~= m then -- the same may be written twice
				table.insert(modules, m)
			end
		end
	end
	return res
end

function M.main(app, ctx)
	local lines = {}
	for event, waiting in vim.spairs(by_event()) do
		local shown = vim.tbl_filter(function(m) return app:matches(event) or app:matches(m.name) end, waiting.modules)
		if #shown > 0 then
			local fired = loader.fired[event]
			table.insert(lines, {
				{ fired and " ⚡" or " · ", fired and "CryoUIOk" or "CryoUIMuted" },
				{ (fired and " " or "") .. event, "CryoUIHeading" },
				{ fired and os.date("  %H:%M:%S", fired) or "  not yet", "CryoUIMuted" },
				item = { trigger = waiting.trigger },
				id = event,
			})
			for i, m in ipairs(shown) do
				local icon = data.icon(m)
				table.insert(lines, {
					{ i == #shown and "    ╰─ " or "    ├─ ", "CryoUITreeLine" },
					{ icon[1] .. " ", icon[2] },
					{ m.name },
					item = { trigger = waiting.trigger, m = m },
					id = event .. "\0" .. m.path,
				})
			end
			table.insert(lines, {})
		end
	end
	if #lines == 0 then
		return { { { " no events match", "CryoUIMuted" } } }
	end
	return vim.tbl_map(function(line) return ui.line.truncate(line, ctx.width) end, lines)
end

function M.info(app, item, ctx)
	if item.m then
		return info.module(app, item.m, ctx)
	end
	local id = item.trigger.id
	local waiting = loader.preview(loader.events[id] and loader.events[id].paths or {})
	local lines = { info.heading(id), {} }
	if #waiting == 0 then
		info.paragraph(lines, "Everything waiting for this has been loaded.", ctx.width)
	else
		info.paragraph(lines, "Would load, in order:", ctx.width)
		table.insert(lines, {})
		for _, m in ipairs(waiting) do
			table.insert(lines, { { "  ○ ", "CryoUIMuted" }, { m.name } })
		end
	end
	vim.list_extend(lines, { {}, { { " e ", "CryoUIKey" }, { "emit", "CryoUIHeading" } } })
	info.paragraph(
		lines,
		"Loads these modules as if the event had happened. Nothing else notices.",
		ctx.width,
		"CryoUIMuted",
		3
	)
	vim.list_extend(lines, { {}, { { " F ", "CryoUIKey" }, { "fire", "CryoUIHeading" } } })
	info.paragraph(
		lines,
		"Triggers the real event in the window behind this one. Everything listening to it reacts.",
		ctx.width,
		"CryoUIMuted",
		3
	)
	return lines
end

function M.status() return { { "events that load modules", "CryoUIMuted" } } end

---@param app Cryo.Manager
---@param trigger Cryo.Trigger
local function fire(app, trigger)
	local simulate = triggers.kind(trigger.kind).simulate
	local win = app.win.previous
	if not vim.api.nvim_win_is_valid(win) then
		return app:notify("the window behind this one is gone", vim.log.levels.WARN)
	end
	if not simulate then
		return app:notify("this happens when that module loads, so load it instead", vim.log.levels.WARN)
	end
	local buf = vim.api.nvim_win_get_buf(win)
	local ok, err = pcall(vim.api.nvim_win_call, win, function() simulate(trigger, buf) end)
	if not ok then
		app:notify(tostring(err), vim.log.levels.ERROR)
	end
	app:refresh()
end

function M.keys(app)
	return {
		{
			"e",
			function()
				local item = app:item()
				if item then
					app:notify(("loaded %d modules"):format(loader.emit(item.trigger.id)))
					app:refresh()
				end
			end,
			desc = "emit",
		},
		{
			"F",
			function()
				local item = app:item()
				if item then
					app:confirm(
						"Fire " .. item.trigger.id,
						"This triggers the real event, and every plugin listening to it will react. For example, BufWritePre can reformat the file.",
						"fire",
						function() fire(app, item.trigger) end
					)
				end
			end,
			desc = "fire",
		},
		{
			"<CR>",
			function()
				local item = app:item()
				if item and item.m then
					app:switch("modules", item.m)
				end
			end,
			desc = "module",
		},
	}
end

return M
