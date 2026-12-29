local M = {}

---Turns all animations on or off. When off, they go straight to their end.
M.enabled = true

M.easing = {
	linear = function(t) return t end,
	out_cubic = function(t) return 1 - (1 - t) ^ 3 end,
}

---Calls `step` with a number going from 0 to 1. It always gets a final call
---with exactly 1, unless stopped.
---@param opts { duration: integer?, easing: (fun(t: number): number)?, step: fun(t: number), done: fun()? }
---@return { stop: fun() }
function M.run(opts)
	local duration = opts.duration or 150
	if not M.enabled or duration <= 0 or #vim.api.nvim_list_uis() == 0 then
		opts.step(1)
		if opts.done then
			opts.done()
		end
		return { stop = function() end }
	end

	local ease = opts.easing or M.easing.out_cubic
	local timer = assert(vim.uv.new_timer())
	local start = vim.uv.hrtime()
	local stopped = false

	local function stop()
		if not stopped then
			stopped = true
			timer:close()
		end
	end

	opts.step(0)
	timer:start(
		16,
		16,
		vim.schedule_wrap(function()
			if stopped then
				return
			end
			local t = math.min(1, (vim.uv.hrtime() - start) / 1e6 / duration)
			if t == 1 then
				stop()
			end
			local ok, err = pcall(opts.step, t == 1 and 1 or ease(t))
			if not ok then
				stop()
				error(err, 0)
			end
			if t == 1 and opts.done then
				opts.done()
			end
		end)
	)
	return { stop = stop }
end

local FRAMES = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

---The current frame of a spinner; redraw about every 80ms to see it turn
---@return string
function M.spinner()
	if not M.enabled then
		return "…"
	end
	return FRAMES[math.floor(vim.uv.now() / 80) % #FRAMES + 1]
end

return M
