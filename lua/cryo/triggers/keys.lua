-- A mapping the plugin makes itself. Until then there's one in its place, that loads
-- the plugin and types the keys again.
local M = {}

---the mappings that were there before, by the trigger's id
---@type table<string, table<string, any>>
local replaced = {}
---the same for those that were put back
---@type table<string, table<string, any>>
local restored = {}

---@return table<string, any> mapping empty if there is none
local function global_mapping(trigger)
	local mapping = vim.fn.maparg(trigger.lhs, trigger.mode, false, true)
	return mapping.buffer == 1 and {} or mapping
end

---@param value any `lhs` or `{ lhs, mode = , desc = }`
---@return Cryo.Trigger[]?
function M.parse(value)
	local spec = type(value) == "table" and value or { value }
	local lhs, modes = spec[1], spec.mode or "n"
	-- a second item would be what to map it to, which is up to the plugin
	if type(lhs) ~= "string" or lhs == "" or spec[2] ~= nil then
		return nil
	end
	local res = {}
	for _, mode in ipairs(type(modes) == "table" and modes or { modes }) do
		if type(mode) ~= "string" or not mode:find("^[nvxsoict]$") then
			return nil
		end
		-- the same however it's written, with <leader> replaced
		local shown = vim.fn.keytrans(vim.keycode(lhs))
		table.insert(res, {
			kind = "keys",
			id = "keys " .. shown .. (mode == "n" and "" or " (" .. mode .. ")"),
			lhs = lhs,
			mode = mode,
			desc = type(spec.desc) == "string" and spec.desc or nil,
		})
	end
	return #res > 0 and res or nil
end

---@param trigger Cryo.Trigger
function M.disarm(trigger)
	local before = replaced[trigger.id]
	if not before then
		return
	end
	replaced[trigger.id] = nil
	pcall(vim.keymap.del, trigger.mode, trigger.lhs)
	if next(before) then
		vim.fn.mapset(trigger.mode, false, before)
	end
	restored[trigger.id] = global_mapping(trigger)
end

---@param trigger Cryo.Trigger
---@return boolean
function M.is_free(trigger)
	local before, now = restored[trigger.id] or {}, global_mapping(trigger)
	return before.rhs == now.rhs and before.callback == now.callback
end

---loads what an operator is waiting for, set while that is cancelled
---@type fun()?
local pending

---For the mapping of an operator, which can't do this itself
function M.resume()
	local run = pending
	pending = nil
	if run then
		run()
	end
end

---@param trigger Cryo.Trigger
---@param load fun(): string[]
---@param paths string[]
function M.arm(trigger, load, paths)
	local lhs, mode = trigger.lhs, trigger.mode
	replaced[trigger.id] = global_mapping(trigger)

	---@param before string what was typed before the keys, and used up by now
	local function run(before)
		local problems = load()
		local shown = vim.fn.keytrans(vim.keycode(lhs))
		if replaced[trigger.id] then
			vim.notify(("%s can't be used yet. %s"):format(shown, table.concat(problems, ", ")), vim.log.levels.WARN)
			return
		end
		if vim.fn.maparg(lhs, mode) == "" and vim.fn.mapcheck(lhs, mode) == "" then
			vim.notify(("%s has no mapping for %s"):format(table.concat(paths, ", "), shown), vim.log.levels.ERROR)
			return
		end
		-- each goes before what else was typed, so the last one comes first. Only the
		-- keys can use mappings, as what's before them already did.
		vim.api.nvim_feedkeys(vim.keycode("<Ignore>" .. lhs), "i", false)
		vim.api.nvim_feedkeys(before, "in", false)
	end

	vim.keymap.set(mode, lhs, function()
		local count = vim.v.count > 0 and tostring(vim.v.count) or ""
		local register = vim.v.register ~= '"' and '"' .. vim.v.register or ""
		if mode == "o" then
			-- "no", and then v, V or CTRL-V if that was typed to change what it works on
			local before = register .. count .. vim.v.operator .. vim.api.nvim_get_mode().mode:sub(3)
			pending = function() run(before) end
			-- nothing can be changed while an operator waits, so do it all again after this
			return "<Esc><Cmd>lua require('cryo.triggers.keys').resume()<CR>"
		end
		run((mode == "n" or mode == "x" or mode == "v") and register .. count or "")
	end, {
		expr = mode == "o",
		desc = trigger.desc or "load " .. table.concat(paths, ", "),
	})
end

return M
