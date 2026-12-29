local M = {}

local ln = require("cryo.ui.line")
local element = require("cryo.ui.element")

---@class Cryo.UI.FlexItem
---@field [1] any an element, a function returning lines, or lines
---@field size integer? fixed size along the direction; without this or `grow`, as big as its content
---@field grow number? share of the space left over
---@field align ("left" | "center" | "right")? rows only

---Places elements beside ("row") or below ("column") each other
---@class Cryo.UI.Flex : Cryo.UI.Element
---@field direction "row" | "column"
---@field gap integer
---@field items Cryo.UI.FlexItem[]
local Flex = {}
Flex.__index = Flex

---@param opts { direction: ("row" | "column")?, gap: integer?, items: Cryo.UI.FlexItem[] }
---@return Cryo.UI.Flex
function Flex.new(opts)
	return setmetatable({ direction = opts.direction or "row", gap = opts.gap or 0, items = opts.items }, Flex)
end

function Flex:render(ctx)
	local row = self.direction == "row"
	local space = (row and ctx.width or ctx.height) - self.gap * math.max(0, #self.items - 1)

	local rendered, sizes, growth = {}, {}, 0
	for i, item in ipairs(self.items) do
		if item.grow then
			growth = growth + item.grow
		else
			local limit = math.max(0, item.size or space)
			rendered[i] = element.render(item[1], {
				width = row and limit or ctx.width,
				height = row and ctx.height or limit,
			})
			sizes[i] = item.size or #rendered[i]
			if row and not item.size then
				sizes[i] = 0
				for _, line in ipairs(rendered[i]) do
					sizes[i] = math.max(sizes[i], ln.width(line))
				end
			end
			space = space - sizes[i]
		end
	end

	space = math.max(space, 0)
	for i, item in ipairs(self.items) do
		if item.grow then
			-- taking from what's left each time means no cell is lost to rounding
			sizes[i] = math.floor(space * item.grow / growth + 0.5)
			space, growth = space - sizes[i], growth - item.grow
			rendered[i] = element.render(item[1], {
				width = row and sizes[i] or ctx.width,
				height = row and ctx.height or sizes[i],
			})
		end
	end

	local res = {}
	if not row then
		for i, lines in ipairs(rendered) do
			local fixed = self.items[i].size or self.items[i].grow
			for y = 1, fixed and sizes[i] or #lines do
				table.insert(res, lines[y] or {})
			end
			for _ = 1, i < #rendered and self.gap or 0 do
				table.insert(res, {})
			end
		end
		return res
	end

	local height = 0
	for _, lines in ipairs(rendered) do
		height = math.max(height, #lines)
	end
	for y = 1, height do
		local line = {}
		for i, lines in ipairs(rendered) do
			local part = lines[y] or {}
			line.item, line.id, line.hl = line.item or part.item, line.id or part.id, line.hl or part.hl
			for _, span in ipairs(ln.fit(part, sizes[i], self.items[i].align)) do
				if part.item ~= nil and span.item == nil then
					span = vim.tbl_extend("force", { item = part.item }, span)
				end
				table.insert(line, span)
			end
			if i < #rendered and self.gap > 0 then
				table.insert(line, { (" "):rep(self.gap) })
			end
		end
		res[y] = line
	end
	return res
end

M.Flex = Flex

return M
