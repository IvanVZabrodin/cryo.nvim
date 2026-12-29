local ln = require("cryo.ui.line")

---@class Cryo.UI.TreeNode
---@field label Cryo.UI.Line
---@field item any
---@field key string unique within the tree, used to remember what is collapsed
---@field children Cryo.UI.TreeNode[]?

---A diagram growing to the right, with each node centred on its children:
---
---           ╭─ a
---     root ─┼─ b
---           ╰─ c ─┬─ d
---                 ╰─ e
---
---@class Cryo.UI.Tree : Cryo.UI.Element
---@field root Cryo.UI.TreeNode
---@field collapsed table<string, boolean>
---@field _nodes { node: Cryo.UI.TreeNode, row: integer, col: integer, stop: integer, parent: integer? }[] where nodes were drawn
local Tree = {}
Tree.__index = Tree

---@param opts { root: Cryo.UI.TreeNode, collapsed: table<string, boolean>? }
---@return Cryo.UI.Tree
function Tree.new(opts) return setmetatable({ root = opts.root, collapsed = opts.collapsed or {}, _nodes = {} }, Tree) end

local LINE = "CryoUITreeLine"
local ns = vim.api.nvim_create_namespace("CryoUITree")

---@return { spans: Cryo.UI.Line, nodes: { node: Cryo.UI.TreeNode, index: integer }[] }[] rows
---@return integer anchor the row that connects to the parent
function Tree:_block(node)
	local label = {}
	for i, span in ipairs(node.label) do
		label[i] = { span[1], span[2], item = node }
	end

	local children = node.children or {}
	if #children > 0 and self.collapsed[node.key] then
		table.insert(label, { " ⊕ " .. self:_count(node), "CryoUIMuted", item = node })
		children = {}
	end
	if #children == 0 then
		return { label }, 1
	end

	local rows, anchors = {}, {}
	for _, child in ipairs(children) do
		local block, anchor = self:_block(child)
		anchors[#rows + anchor] = true
		vim.list_extend(rows, block)
	end
	local first, last
	for row = 1, #rows do
		if anchors[row] then
			first, last = first or row, row
		end
	end
	local middle = math.floor((first + last) / 2)

	local blank = (" "):rep(ln.width(label))
	for row, spans in ipairs(rows) do
		local joint
		if row == middle then
			joint = first == last and "─"
				or row == first and "┬"
				or row == last and "┴"
				or anchors[row] and "┼"
				or "┤"
		elseif anchors[row] then
			joint = row == first and "╭" or row == last and "╰" or "├"
		else
			joint = row > first and row < last and "│" or " "
		end
		local line = row == middle and vim.list_extend({}, label) or { { blank } }
		table.insert(line, { (row == middle and " ─" or "  ") .. joint .. (anchors[row] and "─ " or "  "), LINE })
		rows[row] = vim.list_extend(line, spans)
	end
	return rows, middle
end

---The number of nodes below this one
function Tree:_count(node)
	local n = 0
	for _, child in ipairs(node.children or {}) do
		n = n + 1 + self:_count(child)
	end
	return n
end

function Tree:render()
	local rows = self:_block(self.root)
	self._nodes = {}
	local index = {}
	for row, spans in ipairs(rows) do
		table.insert(spans, 1, { " " })
		local col = 0
		for _, span in ipairs(spans) do
			if span.item and not index[span.item] then
				table.insert(self._nodes, { node = span.item, row = row, col = col })
				index[span.item] = #self._nodes
			end
			col = col + #span[1]
			if span.item then
				self._nodes[index[span.item]].stop = col
			end
		end
	end
	for i, placed in ipairs(self._nodes) do
		if not self.collapsed[placed.node.key] then
			for _, child in ipairs(placed.node.children or {}) do
				self._nodes[index[child]].parent = i
			end
		end
	end
	return rows
end

---@param pane Cryo.UI.Pane
---@return integer? index of the node under the cursor, or else the closest
function Tree:_current(pane)
	local cursor = vim.api.nvim_win_get_cursor(pane.win)
	local _, node = pane.buffer:at(cursor[1], cursor[2])
	local best, best_distance
	for i, placed in ipairs(self._nodes) do
		if placed.node == node then
			return i
		end
		local distance = math.abs(placed.row - cursor[1]) * 1000 + math.abs(placed.col - cursor[2])
		if not best or distance < best_distance then
			best, best_distance = i, distance
		end
	end
	return best
end

function Tree:_go(pane, index)
	local placed = self._nodes[index]
	if placed then
		vim.api.nvim_win_set_cursor(pane.win, { placed.row, placed.col })
		-- the cursor is at its start, so scroll sideways to show all of it
		vim.api.nvim_win_call(pane.win, function()
			local text = vim.api.nvim_get_current_line()
			local start = vim.fn.strdisplaywidth(text:sub(1, placed.col))
			local stop = vim.fn.strdisplaywidth(text:sub(1, placed.stop))
			local left = vim.fn.winsaveview().leftcol
			local wanted = math.min(math.max(left, stop + 1 - pane.width), math.max(0, start - 1))
			if stop + 1 <= pane.width then
				wanted = 0
			end
			if wanted ~= left then
				vim.fn.winrestview({ leftcol = wanted })
			end
		end)
	end
end

---Moves the cursor between nodes
---@param pane Cryo.UI.Pane
---@param direction "up" | "down" | "parent" | "child"
function Tree:move(pane, direction)
	local current = self:_current(pane)
	if not current then
		return
	end
	local from = self._nodes[current]
	if direction == "parent" then
		return self:_go(pane, from.parent or current)
	end

	local best, best_distance
	for i, to in ipairs(self._nodes) do
		local distance
		if direction == "child" then
			distance = to.parent == current and math.abs(to.row - from.row)
		else
			local rows = direction == "down" and to.row - from.row or from.row - to.row
			-- prefers staying in the same column over the closest row
			distance = rows > 0 and rows + math.abs(to.col - from.col) * 0.5
		end
		if distance and (not best or distance < best_distance) then
			best, best_distance = i, distance
		end
	end
	if best then
		self:_go(pane, best)
	end
end

---Marks the node under the cursor, as highlighting the whole line would also
---cover its neighbours. Call this when the cursor moves.
---@param pane Cryo.UI.Pane
function Tree:highlight(pane)
	vim.api.nvim_buf_clear_namespace(pane.buffer.id, ns, 0, -1)
	local current = self:_current(pane)
	if current then
		local placed = self._nodes[current]
		vim.api.nvim_buf_set_extmark(pane.buffer.id, ns, placed.row - 1, placed.col, {
			end_col = placed.stop,
			hl_group = "CryoUICursorLine",
			hl_mode = "combine",
			priority = 5000,
		})
	end
end

---Moves the cursor to the first node for which `test` is true
---@param pane Cryo.UI.Pane
---@param test fun(node: Cryo.UI.TreeNode): boolean
---@return boolean found
function Tree:select(pane, test)
	for i, placed in ipairs(self._nodes) do
		if test(placed.node) then
			self:_go(pane, i)
			return true
		end
	end
	return false
end

---Collapses or expands the node under the cursor
---@param pane Cryo.UI.Pane
function Tree:toggle(pane)
	local current = self:_current(pane)
	local node = current and self._nodes[current].node
	if not node or #(node.children or {}) == 0 then
		return
	end
	self.collapsed[node.key] = not self.collapsed[node.key] or nil
	pane:draw()
	self:select(pane, function(n)
		return n.key == node.key -- drawing may have built new nodes
	end)
	self:highlight(pane)
end

return Tree
