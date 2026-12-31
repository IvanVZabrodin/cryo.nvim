-- Pieces of the details shown beside the lists
local M = {}

local ui = require("cryo.ui")
local loader = require("cryo.loader")
local data = require("cryo.manager.data")

---@param text string
---@return Cryo.UI.Line
function M.heading(text) return { { " " .. text, "CryoUIHeading" } } end

---@param lines Cryo.UI.Line[]
---@param text string
---@param width integer
---@param hl string?
---@param indent integer?
function M.paragraph(lines, text, width, hl, indent)
	indent = indent or 1
	for _, part in ipairs(ui.line.wrap(text, width - indent - 1)) do
		table.insert(lines, { { (" "):rep(indent) }, { part, hl } })
	end
end

---A label and a value, which wraps below itself
---@param lines Cryo.UI.Line[]
---@param label string
---@param value string | Cryo.UI.Line
---@param width integer
---@param hl string?
function M.field(lines, label, value, width, hl)
	local start = { (" %-10s "):format(label), "CryoUIMuted" }
	if type(value) == "table" then
		table.insert(lines, vim.list_extend({ start }, value))
		return
	end
	for i, part in ipairs(ui.line.wrap(value, math.max(8, width - 13))) do
		table.insert(lines, { i == 1 and start or { (" "):rep(12) }, { part, hl } })
	end
end

---Module names that go to that module when clicked
---@param app Cryo.Manager
---@param paths string[]
---@param width integer
---@return Cryo.UI.Line[]
function M.links(app, paths, width)
	local lines, line, used = {}, { { "  " } }, 2
	for _, path in ipairs(paths) do
		local m = loader.modules[path]
		local icon = data.icon(m)
		local w = ui.line.str_width(m.name) + 4
		if used + w > width and used > 2 then
			table.insert(lines, line)
			line, used = { { "  " } }, 2
		end
		local function click() app:switch("modules", m) end
		icon[1], icon.click = icon[1] .. " ", click
		vim.list_extend(line, { icon, { m.name .. "  ", click = click } })
		used = used + w
	end
	table.insert(lines, line)
	return lines
end

---@param m Cryo.LoadedModule
---@return Cryo.UI.Line[]
function M.times(m, width)
	local lines = {}
	local total = data.time(m) or 0
	for _, part in ipairs(data.PARTS) do
		local ms = m.stats[part[1]] / 1e6
		local line = { { ("  %-17s"):format(part[3]), "CryoUIMuted" }, { ("%8s  "):format(data.ms(ms)) } }
		vim.list_extend(line, ui.bar({ { ms, part[2] } }, total, math.max(0, width - 31)))
		table.insert(lines, line)
	end
	return lines
end

---@param app Cryo.Manager
---@param m Cryo.LoadedModule
---@param ctx Cryo.UI.Context
---@return Cryo.UI.Line[]
function M.module(app, m, ctx)
	local w = ctx.width
	local state = data.state(m)
	local icon = data.icon(m)
	local lines = {
		{ { " " .. m.name .. "  ", "CryoUIHeading" }, { icon[1] .. " " .. state, icon[2] } },
		{ { " " .. m.path, "CryoUIMuted" } },
		{},
	}
	if m.error then
		M.paragraph(lines, m.error, w, "CryoUIError")
		table.insert(lines, {})
	end

	M.field(lines, state == "loaded" and "loaded" or "loads", data.why(m), w)
	if m.order then
		M.field(lines, "order", ("#%d"):format(m.order), w)
	end
	local priority = (loader.graph.nodes[m.path] or {}).priority or 0
	if priority > 0 then
		local inherited = priority ~= m.priority
		M.field(lines, "priority", priority .. (inherited and " (from a module that needs it)" or ""), w)
	end
	if m.dir then
		M.field(lines, "folder", vim.fn.fnamemodify(m.dir, ":~"), w)
	elseif m.follows or m.pin then
		M.field(lines, "version", (m.follows or "default branch") .. (m.pin and ", pinned" or ""), w)
	end
	if next(m.events) then
		M.field(lines, "events", data.events(m), w)
	end

	if m.loaded then
		vim.list_extend(lines, { {}, { { " Time  ", "CryoUIHeading" }, { data.ms(data.time(m)) } } })
		vim.list_extend(lines, M.times(m, w))
	end

	for _, group in ipairs({
		{ "Needs", data.needs(m.path) },
		{ "Needed by", data.needed_by(m.path) },
		{
			"Submodules",
			vim.tbl_filter(function(path) return loader.modules[path] ~= nil end, data.unique(m.submodules)),
		},
	}) do
		if #group[2] > 0 then
			vim.list_extend(lines, { {}, M.heading(group[1]) })
			vim.list_extend(lines, M.links(app, group[2], w))
		end
	end

	local options = data.options(m)
	if #options > 0 then
		vim.list_extend(lines, { {}, M.heading("Options") })
		for _, row in ipairs(options) do
			table.insert(
				lines,
				ui.line.truncate({
					{ "  " .. table.concat(row.keys, ".") },
					{ " = ", "CryoUIMuted" },
					{ data.inspect(row.value), "CryoUIValue" },
				}, w)
			)
			table.insert(lines, { { "    " .. data.origin_text(data.origin(m, row.keys)), "CryoUIMuted" } })
		end
	end
	return lines
end

return M
