local ui = require("cryo.ui")
local loader = require("cryo.loader")
local data = require("cryo.manager.data")
local health = require("cryo.manager.health")
local info = require("cryo.manager.info")
local locate = require("cryo.manager.locate")

---@class Cryo.View.Health : Cryo.View
local M = { id = "health", label = "Health" }

local ICONS = { error = { "✗", "CryoUIError" }, warn = { "▲", "CryoUIWarn" }, info = { "●", "CryoUIInfo" } }

---@type Cryo.Problem[]
local problems = {}

function M.enter() problems = health.check() end

function M.main(app, ctx)
	return ui.List
		.new({
			items = vim.tbl_filter(function(problem) return app:matches(problem.title) end, problems),
			id = function(problem) return problem.title end,
			empty = #problems == 0 and "no problems found" or "nothing matches",
			line = function(problem)
				local icon = ICONS[problem.level]
				return { { " " .. icon[1] .. " ", icon[2] }, { problem.title } }
			end,
		})
		:render(ctx)
end

function M.info(_, problem, ctx)
	local lines = {}
	info.paragraph(lines, problem.title, ctx.width, "CryoUIHeading")
	table.insert(lines, {})
	info.paragraph(lines, problem.detail, ctx.width)
	return lines
end

function M.status()
	return {
		{
			#problems == 0 and "all good" or ("%d thing%s to look at"):format(#problems, #problems == 1 and "" or "s"),
			#problems == 0 and "CryoUIOk" or "CryoUIWarn",
		},
	}
end

function M.keys(app)
	return {
		{
			"<CR>",
			function()
				local problem = app:item()
				if not problem then
					return
				elseif problem.option then
					app:jump(locate.option(problem.option.m, problem.option.keys))
				elseif problem.tab then
					app:switch(problem.tab, problem.tab == "tree" and problem.module or nil)
				elseif problem.module then
					app:switch("modules", problem.module)
				else
					local file = loader.origin.file and data.module_file(loader.origin.file)
					app:jump(file and { file = file, line = 1, col = 0 } or nil)
				end
			end,
			desc = "go there",
		},
	}
end

return M
