local ui = require("cryo.ui")
local loader = require("cryo.loader")
local log = require("cryo.log")
local data = require("cryo.manager.data")
local info = require("cryo.manager.info")
local locate = require("cryo.manager.locate")

---@class Cryo.View.Log : Cryo.View
local M = { id = "log", label = "Log", detail = 0.5 }

local errors_only = false
---entries of earlier sessions, while those are shown
---@type Cryo.LogEntry[]?
local past

local function is_error(entry) return entry.level >= vim.log.levels.ERROR end

function M.leave() past = nil end

function M.main(app, ctx)
	local entries = vim.tbl_filter(function(entry)
		local name = entry.module and data.name(entry.module) or ""
		return (not errors_only or is_error(entry)) and (app:matches(name) or app:matches(entry.message))
	end, past or log.entries)
	return ui.Table
		.new({
			rows = entries,
			id = function(entry) return tostring(entry) end,
			empty = errors_only and "no errors" or "nothing was logged",
			columns = {
				{
					cell = function(entry)
						return { os.date(past and "%d %b %H:%M" or "%H:%M:%S", entry.time), "CryoUIMuted" }
					end,
				},
				{
					cell = function(entry)
						return is_error(entry) and { "✗", "CryoUIError" }
							or entry.level >= vim.log.levels.WARN and { "▲", "CryoUIWarn" }
							or { "·", "CryoUIMuted" }
					end,
				},
				{ max = 20, cell = function(entry) return entry.module and data.name(entry.module) or "" end },
				{
					grow = 1,
					cell = function(entry)
						-- the details show the whole path
						local message = entry.message:match("^[^\n]*"):gsub("^%S*/([^/%s]+:%d+:)", "%1")
						return { message, is_error(entry) and "CryoUIError" or "CryoUIMuted" }
					end,
				},
			},
		})
		:render(ctx)
end

function M.info(app, entry, ctx)
	local w = ctx.width
	local lines = {
		{
			{ " " .. (entry.module and data.name(entry.module) or "cryo"), "CryoUIHeading" },
			{ os.date(past and "  %d %B %Y %H:%M:%S" or "  %H:%M:%S", entry.time), "CryoUIMuted" },
		},
		{},
	}
	info.paragraph(lines, entry.message, w, is_error(entry) and "CryoUIError" or nil)

	local places = is_error(entry) and locate.errors(entry) or {}
	if #places > 0 then
		vim.list_extend(lines, { {}, info.heading("Where it happened") })
		for i, place in ipairs(places) do
			local shown = vim.fn.fnamemodify(place.file, ":~") .. ":" .. place.line
			-- the end of a path says more than its start
			local limit = w - 4
			if ui.line.str_width(shown) > limit then
				shown = "…" .. shown:sub(-(limit - 1))
			end
			table.insert(lines, {
				{ i == 1 and " → " or "   ", "CryoUIOk" },
				{ shown, "CryoUIName", click = function() app:jump(place) end },
			})
		end
	end
	if entry.trace then
		vim.list_extend(lines, { {}, info.heading("Traceback") })
		info.paragraph(lines, entry.trace, w, "CryoUIMuted")
	end
	return lines
end

function M.status()
	local count = #vim.tbl_filter(is_error, past or log.entries)
	return {
		{ past and "earlier sessions  " or "", "CryoUIMuted" },
		{
			count == 0 and "no errors" or ("%d error%s"):format(count, count == 1 and "" or "s"),
			count == 0 and "CryoUIOk" or "CryoUIError",
		},
	}
end

function M.keys(app)
	return {
		{
			"<CR>",
			function()
				local entry = app:item()
				if entry then
					local place = is_error(entry) and locate.errors(entry)[1]
					if place then
						app:jump(place)
					elseif loader.modules[entry.module] then
						app:switch("modules", loader.modules[entry.module])
					end
				end
			end,
			desc = "open",
		},
		{
			"e",
			function()
				errors_only = not errors_only
				app:refresh()
				app:_place()
			end,
			desc = "errors only",
		},
		{
			"p",
			function()
				past = not past and log.past() or nil
				vim.api.nvim_win_set_cursor(app.win.panes.main.win, { 1, 0 })
				app:refresh()
				app:_place()
			end,
			desc = "earlier/now",
		},
		{
			"l",
			function()
				local entry = app:item()
				local m = entry and entry.module and loader.modules[entry.module]
				if m then
					require("cryo.manager.actions").load(app, m)
				end
			end,
			desc = "retry",
		},
		{
			"y",
			function()
				local entry = app:item()
				if entry then
					vim.fn.setreg("+", entry.trace or entry.message)
					app:notify("copied")
				end
			end,
			desc = "copy",
		},
	}
end

return M
