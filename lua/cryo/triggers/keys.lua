-- A mapping the plugin makes itself. Until then there's one in its place, that loads
-- the plugin and types the keys again.
local M = {}

---the mappings that were there before, by the trigger's id
---@type table<string, table<string, any>>
local replaced = {}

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
end

---@param trigger Cryo.Trigger
---@param load fun()
---@param paths string[]
function M.arm(trigger, load, paths)
	local lhs, mode = trigger.lhs, trigger.mode
	local before = vim.fn.maparg(lhs, mode, false, true)
	replaced[trigger.id] = before.buffer == 1 and {} or before

	vim.keymap.set(mode, lhs, function()
		-- typed before the keys, so these were already used up
		local count, register = vim.v.count, vim.v.register
		load()
		M.disarm(trigger) -- if nothing was loaded
		if vim.fn.maparg(lhs, mode) == "" and vim.fn.mapcheck(lhs, mode) == "" then
			vim.notify(
				("%s has no mapping for %s"):format(table.concat(paths, ", "), vim.fn.keytrans(vim.keycode(lhs))),
				vim.log.levels.ERROR
			)
			return
		end
		local typed = lhs
		if mode == "n" or mode == "x" or mode == "v" then
			typed = (register ~= '"' and '"' .. register or "") .. (count > 0 and count or "") .. lhs
		end
		-- before what else was typed; these can use mappings, unlike with "n"
		vim.api.nvim_feedkeys(vim.keycode("<Ignore>" .. typed), "i", false)
	end, {
		-- the only way to keep an operator waiting for the rest
		expr = mode == "o",
		desc = trigger.desc or "load " .. table.concat(paths, ", "),
	})
end

return M
