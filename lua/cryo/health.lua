-- For `:checkhealth cryo`
local M = {}

function M.check()
	vim.health.start("cryo")
	local problems = require("cryo.manager.health").check()
	for _, problem in ipairs(problems) do
		vim.health[problem.level](problem.title .. "\n" .. problem.detail)
	end
	if #problems == 0 then
		vim.health.ok("no problems found")
	end
end

return M
