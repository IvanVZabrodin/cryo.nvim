local M = {}

local ln = require("cryo.ui.line")

---Fixed text, wrapped or cut off at the available width
---@class Cryo.UI.Text : Cryo.UI.Element
---@field lines (string | Cryo.UI.Line)[]
---@field hl string?
---@field align ("left" | "center" | "right")?
---@field wrap boolean? only applies to lines given as strings
local Text = {}
Text.__index = Text

---@param opts { [1]: string?, lines: (string | Cryo.UI.Line)[]?, hl: string?, align: string?, wrap: boolean? }
---@return Cryo.UI.Text
function Text.new(opts)
	return setmetatable({
		lines = opts.lines or vim.split(opts[1] or "", "\n", { plain = true }),
		hl = opts.hl,
		align = opts.align,
		wrap = opts.wrap,
	}, Text)
end

function Text:render(ctx)
	local res = {}
	for _, line in ipairs(self.lines) do
		if type(line) == "table" then
			table.insert(res, self.align and ln.fit(line, ctx.width, self.align) or ln.truncate(line, ctx.width))
		else
			for _, part in ipairs(self.wrap and ln.wrap(line, ctx.width) or { line }) do
				local l = { { part, self.hl } }
				table.insert(res, self.align and ln.fit(l, ctx.width, self.align) or ln.truncate(l, ctx.width))
			end
		end
	end
	return res
end

M.Text = Text

---Draws an element, a function returning lines, or plain lines
---@param e Cryo.UI.Element | (fun(ctx: Cryo.UI.Context): Cryo.UI.Line[]) | Cryo.UI.Line[]
---@param ctx Cryo.UI.Context
---@return Cryo.UI.Line[]
function M.render(e, ctx)
	if type(e) == "function" then
		return M.render(e(ctx), ctx)
	elseif type(e.render) == "function" then
		return e:render(ctx)
	end
	return e --[[@as Cryo.UI.Line[] ]]
end

return M
