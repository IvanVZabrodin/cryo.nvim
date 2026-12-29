-- Helpers for `Cryo.UI.Line`s. Widths are in screen cells, not bytes.
local M = {}

local function str_width(s)
	-- the fast path matters: this runs for every span of every redraw
	return s:find("[^\32-\126]") and vim.api.nvim_strwidth(s) or #s
end
M.str_width = str_width

---@param line Cryo.UI.Line
---@return integer
function M.width(line)
	local w = 0
	for _, span in ipairs(line) do
		w = w + str_width(span[1])
	end
	return w
end

---A copy of the line's properties without its spans
local function like(line) return { hl = line.hl, item = line.item, id = line.id } end

---@param s string
---@param width integer
function M.str_truncate(s, width)
	if str_width(s) <= width then
		return s
	elseif width <= 0 then
		return ""
	end
	local n = math.min(width, vim.fn.strchars(s))
	local res
	repeat
		n = n - 1
		res = vim.fn.strcharpart(s, 0, n)
	until str_width(res) <= width - 1
	return res .. "…"
end

---@param line Cryo.UI.Line
---@param width integer
---@return Cryo.UI.Line
function M.truncate(line, width)
	if M.width(line) <= width then
		return line
	end
	local res, used = like(line), 0
	for _, span in ipairs(line) do
		local w = str_width(span[1])
		if used + w > width or (used + w == width and span ~= line[#line]) then
			local cut = vim.tbl_extend("force", {}, span)
			-- an exact fit still needs to show that more was cut off
			cut[1] = M.str_truncate(used + w == width and span[1] .. " " or span[1], width - used)
			table.insert(res, cut)
			break
		end
		table.insert(res, span)
		used = used + w
	end
	return res
end

---Truncates or pads to exactly `width`
---@param line Cryo.UI.Line
---@param width integer
---@param align ("left" | "center" | "right")?
---@return Cryo.UI.Line
function M.fit(line, width, align)
	line = M.truncate(line, width)
	local space = width - M.width(line)
	if space <= 0 then
		return line
	end
	local before = align == "right" and space or align == "center" and math.floor(space / 2) or 0
	local res = like(line)
	if before > 0 then
		table.insert(res, { (" "):rep(before) })
	end
	vim.list_extend(res, line)
	if space > before then
		table.insert(res, { (" "):rep(space - before) })
	end
	return res
end

---Splits text into lines of at most `width`, between words where possible
---@param text string
---@param width integer
---@return string[]
function M.wrap(text, width)
	width = math.max(width, 1)
	local res = {}
	for paragraph in vim.gsplit(text, "\n", { plain = true }) do
		paragraph = paragraph:gsub("\t", "  ")
		local current = paragraph:match("^%s*")
		local empty = true
		for word in paragraph:gmatch("%S+") do
			if not empty and str_width(current) + 1 + str_width(word) > width then
				table.insert(res, current)
				current, empty = "", true
			end
			current = current .. (empty and "" or " ") .. word
			empty = false
			while str_width(current) > width do
				local n = vim.fn.strchars(current)
				repeat
					n = n - 1
				until n <= 1 or str_width(vim.fn.strcharpart(current, 0, n)) <= width
				table.insert(res, vim.fn.strcharpart(current, 0, n))
				current = vim.fn.strcharpart(current, n)
				if current == "" then
					empty = true
					break
				end
			end
		end
		if not empty or paragraph:match("^%s*$") then
			table.insert(res, empty and "" or current)
		end
	end
	return res
end

return M
