-- An autocommand event, optionally with a pattern and a condition: "InsertEnter",
-- "User Foo" or { "BufReadPost", pattern = "*.md", when = function(ev) }
local M = {}

local replay = require("cryo.replay")

---a number for each condition, as modules only share an event if theirs is the same
---@type table<function, integer>
local conditions = {}
local count = 0

---@param when function
---@return integer
local function number(when)
	if not conditions[when] then
		count = count + 1
		conditions[when] = count
	end
	return conditions[when]
end

---@param value any
---@return Cryo.Trigger[]?
function M.parse(value)
	local when
	if type(value) == "table" then
		if
			type(value[1]) ~= "string"
			or value[2] ~= nil
			or value.pattern ~= nil and type(value.pattern) ~= "string"
			or value.when ~= nil and type(value.when) ~= "function"
		then
			return nil
		end
		when = value.when
		value = value[1] .. (value.pattern and " " .. value.pattern or "")
	elseif type(value) ~= "string" then
		return nil
	end
	local event, pattern = value:match("^(%S+)%s*(.*)$")
	-- `exists` alone also takes several with commas between them, which can't be used
	if not event or not event:find("^%a+$") or vim.fn.exists("##" .. event) == 0 then
		return nil
	end
	return {
		{
			kind = "event",
			id = value .. (when and (" (condition %d)"):format(number(when)) or ""),
			event = event,
			pattern = pattern ~= "" and pattern or nil,
			when = when,
		},
	}
end

---@param trigger Cryo.Trigger
---@param load fun(): string[]
function M.arm(trigger, load)
	local done = false
	vim.api.nvim_create_autocmd(trigger.event, {
		pattern = trigger.pattern,
		once = trigger.when == nil,
		callback = function(ev)
			if done then
				return true -- it happened again while loading
			elseif trigger.when then
				local ok, res = pcall(trigger.when, ev)
				if not ok then
					vim.notify_once(("the condition for %s failed: %s"):format(trigger.id, res), vim.log.levels.ERROR)
				end
				if not ok or not res then
					return
				end
			end
			done = true
			local before = replay.snapshot(ev.event)
			load()
			replay.run(ev, before)
			return true -- which deletes this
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
