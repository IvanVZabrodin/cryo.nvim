local ln = require("cryo.ui.line")

---One line per item
---@class Cryo.UI.List : Cryo.UI.Element
---@field items any[]
---@field line fun(item: any, ctx: Cryo.UI.Context): Cryo.UI.Line
---@field id (fun(item: any): string)?
---@field empty string? shown when there are no items
local List = {}
List.__index = List

---@param opts { items: any[], line: (fun(item: any, ctx: Cryo.UI.Context): Cryo.UI.Line), id: (fun(item: any): string)?, empty: string? }
---@return Cryo.UI.List
function List.new(opts)
	return setmetatable({ items = opts.items, line = opts.line, id = opts.id, empty = opts.empty }, List)
end

function List:render(ctx)
	if #self.items == 0 then
		return { { { " " .. (self.empty or "nothing here"), "CryoUIMuted" } } }
	end
	return vim.tbl_map(function(item)
		local line = ln.truncate(self.line(item, ctx), ctx.width)
		line.item = item
		line.id = self.id and self.id(item) or line.id
		return line
	end, self.items)
end

return List
