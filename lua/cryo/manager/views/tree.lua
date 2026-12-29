local ui = require("cryo.ui")
local loader = require("cryo.loader")
local data = require("cryo.manager.data")
local info = require("cryo.manager.info")
local actions = require("cryo.manager.actions")

---@class Cryo.View.Tree : Cryo.View
local M = { id = "tree", label = "Tree", detail = 0.3, cursorline = false }

local reversed = false
---@type string[] paths of the modules zoomed into
local zoom = {}
local collapsed = {}
---@type Cryo.UI.Tree
local tree

---@return { path: string, submodule: boolean? }[]
local function children(path)
	if reversed then
		return vim.tbl_map(function(p) return { path = p } end, data.needed_by(path))
	end
	local res, seen = {}, {}
	for _, p in ipairs(data.needs(path)) do
		seen[p] = true
		table.insert(res, { path = p })
	end
	for _, p in ipairs(loader.modules[path].submodules) do
		if not seen[p] and loader.modules[p] then
			seen[p] = true
			table.insert(res, { path = p, submodule = true })
		end
	end
	return res
end

---@return string[] the modules nothing else leads to
local function roots()
	local reached = {}
	for path in pairs(loader.modules) do
		for _, child in ipairs(children(path)) do
			reached[child.path] = true
		end
	end
	local res, visited = {}, {}
	local function visit(path)
		if not visited[path] then
			visited[path] = true
			for _, child in ipairs(children(path)) do
				visit(child.path)
			end
		end
	end
	for _, m in ipairs(data.modules()) do
		if not reached[m.path] then
			table.insert(res, m.path)
			visit(m.path)
		end
	end
	-- modules in a cycle all lead to each other, so pick one to start at
	for _, m in ipairs(data.modules()) do
		if not visited[m.path] then
			table.insert(res, m.path)
			visit(m.path)
		end
	end
	return res
end

---@param app Cryo.Manager
---@return Cryo.UI.TreeNode
local function build(app)
	-- A module needed in several places is only drawn in full at the one closest
	-- to the root. This goes through them level by level to find which that is.
	local home = {}
	local queue = {}
	for _, path in ipairs(zoom[#zoom] and { zoom[#zoom] } or roots()) do
		home[path] = path
		table.insert(queue, { path, path })
	end
	local at = 1
	while queue[at] do
		local path, key = queue[at][1], queue[at][2]
		for _, child in ipairs(children(path)) do
			if not home[child.path] then
				home[child.path] = key .. ">" .. child.path
				table.insert(queue, { child.path, home[child.path] })
			end
		end
		at = at + 1
	end

	local function node(path, key, above, submodule)
		local m = loader.modules[path]
		local icon = data.icon(m)
		icon[1] = icon[1] .. " "
		local name_hl = submodule and "CryoUIMuted" or nil
		if app.filter ~= "" and app:matches(m.name) then
			name_hl = "CryoUIMatch"
		elseif app.filter ~= "" then
			name_hl = "CryoUIMuted"
		end
		local res = { label = { icon, { m.name, name_hl } }, item = m, key = key, children = {} }

		local priority = loader.graph.nodes[path].priority
		if priority > 0 then
			table.insert(res.label, { " ^" .. priority, "CryoUIKey" })
		end
		local below = children(path)
		if above[path] then
			table.insert(res.label, { " ∞ loop", "CryoUIError" })
			return res
		elseif home[path] ~= key and #below > 0 then
			table.insert(res.label, { " ↑", "CryoUIMuted" })
			return res
		end
		above[path] = true
		for _, child in ipairs(below) do
			table.insert(res.children, node(child.path, key .. ">" .. child.path, above, child.submodule))
		end
		above[path] = nil
		return res
	end

	if zoom[#zoom] then
		return node(zoom[#zoom], zoom[#zoom], {})
	end
	local root = { label = { { "◆ ", "CryoUIInfo" }, { "cryo", "CryoUIHeading" } }, key = "", children = {} }
	for _, path in ipairs(roots()) do
		table.insert(root.children, node(path, path, {}))
	end
	return root
end

---@type string | true | nil the module to put the cursor on, or true for the root
local target

function M.enter(_, m)
	if m then
		zoom = {}
	end
	target = m and m.path or true
end

function M.cursor(app) tree:highlight(app.win.panes.main) end

function M.place(app)
	local pane = app.win.panes.main
	local wanted = target
	target = nil
	if wanted == nil and app.filter == "" then
		return
	end
	local found = tree:select(pane, function(node)
		if wanted == true then
			return node == tree.root
		end
		return node.item ~= nil and (wanted and node.item.path == wanted or not wanted and app:matches(node.item.name))
	end)
	if found then
		vim.api.nvim_win_call(pane.win, function() vim.cmd("normal! zz") end)
	end
end

function M.main(app, ctx)
	tree = tree or ui.Tree.new({ root = nil, collapsed = collapsed })
	tree.root = build(app)
	return tree:render(ctx)
end

---@return Cryo.LoadedModule?
local function selected(app)
	local node = app:item()
	return node and node.item
end

function M.info(app, node, ctx)
	if node.item then
		return info.module(app, node.item, ctx)
	end
	local lines = { info.heading("Load tree"), {} }
	info.paragraph(
		lines,
		reversed and "Each module leads to the ones that need it."
			or "Each module leads to what it needs, which is loaded before it.",
		ctx.width
	)
	table.insert(lines, {})
	for _, state in ipairs(data.STATES) do
		local icon = data.ICONS[state]
		table.insert(lines, { { "  " .. icon[1] .. " ", icon[2] }, { state } })
	end
	vim.list_extend(lines, {
		{ { "  ↑ ", "CryoUIMuted" }, { "drawn in full elsewhere" } },
		{ { "  ∞ ", "CryoUIError" }, { "circular dependency" } },
		{ { "  ^", "CryoUIKey" }, { "n priority above 0" } },
	})
	if not reversed then
		table.insert(lines, { { "  gray", "CryoUIMuted" }, { " submodule, loads by itself" } })
	end
	return lines
end

function M.status()
	local line = { { reversed and "what needs each module" or "what each module needs", "CryoUIMuted" } }
	if zoom[#zoom] then
		vim.list_extend(line, { { "  in ", "CryoUIMuted" }, { data.name(zoom[#zoom]), "CryoUIName" } })
	end
	return line
end

function M.keys(app)
	local pane = app.win.panes.main
	local function move(direction)
		return function() tree:move(pane, direction) end
	end
	local function redraw()
		target = true
		app:refresh()
		M.place(app)
		app:refresh()
	end
	local keys = {
		{ "h", move("parent") },
		{ "<Left>", move("parent") },
		{ "l", move("child"), show = "hjkl", desc = "move" },
		{ "<Right>", move("child") },
		{ "j", move("down") },
		{ "<Down>", move("down") },
		{ "k", move("up") },
		{ "<Up>", move("up") },
		{ "<CR>", function() tree:toggle(pane) end, desc = "fold" },
		{
			"r",
			function()
				reversed = not reversed
				redraw()
			end,
			desc = "reverse",
		},
		{
			"z",
			function()
				local m = selected(app)
				if m and m.path ~= zoom[#zoom] then
					table.insert(zoom, m.path)
					redraw()
				end
			end,
			desc = "zoom",
		},
		{
			"u",
			function()
				if table.remove(zoom) then
					redraw()
				end
			end,
			desc = "back",
		},
		{
			"a",
			function()
				if next(collapsed) then
					for key in pairs(collapsed) do
						collapsed[key] = nil
					end
				else
					for _, child in ipairs(tree.root.children) do
						collapsed[child.key] = #child.children > 0 or nil
					end
				end
				redraw()
			end,
			desc = "fold all",
			hidden = true,
		},
	}
	for _, key in ipairs(actions.keys(app, function() return selected(app) end)) do
		if key[1] == "l" then
			key[1] = "L"
		else
			key.hidden = true
		end
		table.insert(keys, key)
	end
	return keys
end

return M
