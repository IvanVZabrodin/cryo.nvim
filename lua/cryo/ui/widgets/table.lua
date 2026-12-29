local ln = require("cryo.ui.line")

---@class Cryo.UI.Column
---@field title string?
---@field cell fun(row: any, width: integer?): string | Cryo.UI.Span | Cryo.UI.Line gets the width if the column grows
---@field align ("left" | "center" | "right")?
---@field max integer? widest the column can be
---@field grow number? takes a share of the remaining width instead of fitting its content

---Rows in aligned columns
---@class Cryo.UI.Table : Cryo.UI.Element
---@field columns Cryo.UI.Column[]
---@field rows any[]
---@field id (fun(row: any): string)?
---@field empty string?
---@field gap integer
local Table = {}
Table.__index = Table

---@param opts { columns: Cryo.UI.Column[], rows: any[], id: (fun(row: any): string)?, empty: string?, gap: integer? }
---@return Cryo.UI.Table
function Table.new(opts)
	return setmetatable({
		columns = opts.columns,
		rows = opts.rows,
		id = opts.id,
		empty = opts.empty,
		gap = opts.gap or 2,
	}, Table)
end

local function to_line(cell)
	if type(cell) == "string" then
		return { { cell } }
	elseif type(cell[1]) == "string" then
		return { cell }
	end
	return cell
end

function Table:render(ctx)
	if #self.rows == 0 then
		return { { { " " .. (self.empty or "nothing here"), "CryoUIMuted" } } }
	end

	local widths, cells = {}, {}
	local space, growth = ctx.width - self.gap * (#self.columns - 1) - 1, 0
	local titled = false
	for c, column in ipairs(self.columns) do
		titled = titled or column.title ~= nil
		if column.grow then
			growth = growth + column.grow
		else
			widths[c], cells[c] = ln.str_width(column.title or ""), {}
			for r, row in ipairs(self.rows) do
				cells[c][r] = to_line(column.cell(row))
				widths[c] = math.max(widths[c], ln.width(cells[c][r]))
			end
			widths[c] = math.min(widths[c], column.max or widths[c])
			space = space - widths[c]
		end
	end
	space = math.max(space, 0)
	for c, column in ipairs(self.columns) do
		if column.grow then
			widths[c], cells[c] = math.floor(space * column.grow / growth), {}
			for r, row in ipairs(self.rows) do
				cells[c][r] = to_line(column.cell(row, widths[c]))
			end
		end
	end

	local function join(get)
		local line = { { " " } }
		for c, column in ipairs(self.columns) do
			vim.list_extend(line, ln.fit(get(c), widths[c], column.align))
			if c < #self.columns then
				table.insert(line, { (" "):rep(self.gap) })
			end
		end
		return line
	end

	local res = {}
	if titled then
		table.insert(res, join(function(c) return { { self.columns[c].title or "", "CryoUIMuted" } } end))
	end
	for r, row in ipairs(self.rows) do
		local line = ln.truncate(join(function(c) return cells[c][r] end), ctx.width)
		line.item = row
		line.id = self.id and self.id(row)
		table.insert(res, line)
	end
	return res
end

return Table
