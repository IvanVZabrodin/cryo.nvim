-- An autocommand event, optionally with a pattern: "InsertEnter" or "User Foo"
local M = {}

local replay = require("cryo.replay")

---@param value any
---@return Cryo.Trigger[]?
function M.parse(value)
	if type(value) ~= "string" then
		return nil
	end
	local event, pattern = value:match("^(%S+)%s*(.*)$")
	-- `exists` alone also takes several with commas between them, which can't be used
	if not event or not event:find("^%a+$") or vim.fn.exists("##" .. event) == 0 then
		return nil
	end
	return { { kind = "event", id = value, event = event, pattern = pattern ~= "" and pattern or nil } }
end

---@param trigger Cryo.Trigger
---@param load fun()
function M.arm(trigger, load)
	vim.api.nvim_create_autocmd(trigger.event, {
		pattern = trigger.pattern,
		once = true,
		callback = function(ev)
			local before = replay.snapshot(ev.event)
			load()
			replay.run(ev, before)
		end,
	})
end

---@param trigger Cryo.Trigger
---@param buf integer
function M.simulate(trigger, buf)
	vim.api.nvim_exec_autocmds(trigger.event, {
		modeline = false,
		pattern = trigger.pattern,
		buffer = not trigger.pattern and buf or nil,
	})
end

return M
