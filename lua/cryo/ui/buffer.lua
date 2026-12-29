local M = {}

local ns = vim.api.nvim_create_namespace("CryoUI")

---A scratch buffer showing styled lines. Only what changed since the last call
---to `set` is written.
---@class Cryo.UI.Buffer
---@field id integer
---@field lines Cryo.UI.Line[]
---@field _sigs string[]? describes the drawn lines
local Buffer = {}
Buffer.__index = Buffer

---@return Cryo.UI.Buffer
function Buffer.new()
	local id = vim.api.nvim_create_buf(false, true)
	vim.bo[id].bufhidden = "hide"
	vim.bo[id].modifiable = false
	vim.bo[id].undolevels = -1
	return setmetatable({ id = id, lines = {} }, Buffer)
end

function Buffer:is_valid() return vim.api.nvim_buf_is_valid(self.id) end

---@param line Cryo.UI.Line
---@return string text, string signature
local function flatten(line)
	local text, sig = {}, { line.hl or "" }
	for i, span in ipairs(line) do
		local s = span[1]:gsub("[\r\n]", " ")
		text[i] = s
		sig[#sig + 1] = s
		sig[#sig + 1] = span[2] or ""
	end
	return table.concat(text), table.concat(sig, "\1")
end

---@param lines Cryo.UI.Line[]
---@return boolean changed whether anything was redrawn
function Buffer:set(lines)
	if not self:is_valid() then
		return false
	end
	if #lines == 0 then
		lines = { {} } -- a buffer can't have no lines
	end

	local texts, sigs = {}, {}
	for i, line in ipairs(lines) do
		texts[i], sigs[i] = flatten(line)
	end
	-- always replaced, as items and callbacks may change when the text doesn't
	self.lines = lines

	local old = self._sigs
	local first, same_after = 1, 0
	if old then
		while first <= #sigs and first <= #old and sigs[first] == old[first] do
			first = first + 1
		end
		if first > #sigs and #sigs == #old then
			return false
		end
		while same_after < math.min(#sigs, #old) - first + 1 and sigs[#sigs - same_after] == old[#old - same_after] do
			same_after = same_after + 1
		end
	end
	self._sigs = sigs

	local last, old_last = #sigs - same_after, old and #old - same_after or -1
	vim.api.nvim_buf_clear_namespace(self.id, ns, first - 1, old_last)
	vim.bo[self.id].modifiable = true
	vim.api.nvim_buf_set_lines(self.id, first - 1, old_last, false, vim.list_slice(texts, first, last))
	vim.bo[self.id].modifiable = false
	vim.bo[self.id].modified = false

	for row = first, last do
		local col = 0
		for _, span in ipairs(lines[row]) do
			local stop = col + #span[1]
			if span[2] and stop > col then
				vim.api.nvim_buf_set_extmark(self.id, ns, row - 1, col, { end_col = stop, hl_group = span[2] })
			end
			col = stop
		end
		if lines[row].hl then
			vim.api.nvim_buf_set_extmark(self.id, ns, row - 1, 0, { line_hl_group = lines[row].hl })
		end
	end
	return true
end

---@param row integer 1-based
---@param col integer 0-based byte
---@return Cryo.UI.Span? span
---@return any item from the span, or else from its line
function Buffer:at(row, col)
	local line = self.lines[row]
	if not line then
		return nil, nil
	end
	local stop = 0
	for _, span in ipairs(line) do
		stop = stop + #span[1]
		if col < stop then
			return span, span.item == nil and line.item or span.item
		end
	end
	return nil, line.item
end

---@param id string
---@return integer? row
function Buffer:find(id)
	for row, line in ipairs(self.lines) do
		if line.id == id then
			return row
		end
	end
end

function Buffer:delete()
	if self:is_valid() then
		vim.api.nvim_buf_delete(self.id, { force = true })
	end
end

M.Buffer = Buffer

return M
