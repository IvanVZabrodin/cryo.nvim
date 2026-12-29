local M = {}

local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }
local LEVELS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

---A horizontal bar made of segments, exact to an eighth of a cell
---@param segments { [1]: number, [2]: string }[] value and highlight
---@param max number the value that fills the width
---@param width integer
---@return Cryo.UI.Line
function M.bar(segments, max, width)
	local line = {}
	if max <= 0 or width <= 0 then
		return line
	end
	local total, drawn = 0, 0
	for i, segment in ipairs(segments) do
		total = math.min(total + math.max(segment[1], 0), max)
		local eighths = math.floor(total / max * width * 8 + 0.5)
		-- only the end of the bar can be a partial cell
		local full = i == #segments and math.floor(eighths / 8) or math.floor(eighths / 8 + 0.5)
		local text = ("█"):rep(full - drawn)
		if i == #segments then
			-- something this small should still be visible
			local part = eighths == 0 and total > 0 and 1 or eighths % 8
			text = text .. (full >= drawn and full < width and EIGHTHS[part] or "")
		end
		if text ~= "" then
			table.insert(line, { text, segment[2] })
		end
		drawn = math.max(drawn, full)
	end
	return line
end

---A tiny column chart, one cell per value
---@param values number[]
---@param width integer shows the last `width` values
---@param hl string?
---@return Cryo.UI.Line
function M.sparkline(values, width, hl)
	values = vim.list_slice(values, math.max(1, #values - width + 1))
	local max = 0
	for _, v in ipairs(values) do
		max = math.max(max, v)
	end
	local text = {}
	for i, v in ipairs(values) do
		text[i] = LEVELS[max > 0 and math.max(1, math.ceil(v / max * #LEVELS)) or 1]
	end
	return { { table.concat(text), hl } }
end

return M
