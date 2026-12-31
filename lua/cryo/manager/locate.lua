-- Finds where in the source modules, options and errors are
local M = {}

local loader = require("cryo.loader")
local data = require("cryo.manager.data")

---@class Cryo.Location
---@field file string
---@field line integer 1-based
---@field col integer 0-based

---@return TSNode? root
---@return string text
local function parse(file)
	local handle = io.open(file, "r")
	if not handle then
		return nil, ""
	end
	local text = handle:read("*a")
	handle:close()
	local ok, parser = pcall(vim.treesitter.get_string_parser, text, "lua")
	return ok and parser:parse()[1]:root() or nil, text
end

local function string_value(node, text)
	if node and node:type() == "string" then
		return (vim.treesitter.get_node_text(node, text):match("^[\"'](.*)[\"']$"))
	end
end

---@return table<string | integer, { node: TSNode, value: TSNode }> fields of a table constructor
local function fields(table_node, text)
	local res, index = {}, 0
	for field in table_node:iter_children() do
		if field:type() == "field" then
			local name, value = field:field("name")[1], field:field("value")[1]
			if name then
				local key = string_value(name, text) or vim.treesitter.get_node_text(name, text)
				res[key] = { node = field, value = value }
			else
				index = index + 1
				res[index] = { node = field, value = value }
			end
		end
	end
	return res
end

---Follows keys into a table constructor as far as they go
---@return TSNode? node
---@return integer depth
local function descend(table_node, keys, text)
	local node, depth = nil, 0
	for _, key in ipairs(keys) do
		if not table_node or table_node:type() ~= "table_constructor" then
			break
		end
		local field = fields(table_node, text)[key]
		if not field then
			break
		end
		node, table_node, depth = field.node, field.value, depth + 1
	end
	return node, depth
end

---@param root TSNode
---@param test fun(node: TSNode): boolean?
local function walk(root, test)
	if test(root) then
		return
	end
	for child in root:iter_children() do
		walk(child, test)
	end
end

---The tables describing a module, and the bare strings that name it
local function specs(root, refs, text)
	local tables, names = {}, {}
	walk(root, function(node)
		if node:type() == "table_constructor" then
			local f = fields(node, text)
			local path = f[1] and string_value(f[1].value, text)
				or f.path and string_value(f.path.value, text)
				or f.dir and string_value(f.dir.value, text)
			if path and refs[path] then
				table.insert(tables, { node = node, fields = f })
			end
		elseif node:type() == "string" and refs[string_value(node, text) or ""] then
			table.insert(names, node)
		end
	end)
	return tables, names
end

local function location(file, node)
	local row, col = node:start()
	return { file = file, line = row + 1, col = col }
end

---The files mentioning a module, the most specific to the user first
local function files(m)
	local res = {}
	if loader.origin.file then
		table.insert(res, data.module_file(loader.origin.file))
	end
	for i = #m.sources, 1, -1 do
		if m.sources[i].file then
			table.insert(res, data.module_file(m.sources[i].file))
		end
	end
	return data.unique(res)
end

---Where a module is described
---@return Cryo.Location?
function M.module(m)
	local fallback
	for _, file in ipairs(files(m)) do
		local root, text = parse(file)
		if root then
			local tables, names = specs(root, m.refs, text)
			if tables[1] then
				return location(file, tables[1].node)
			end
			fallback = fallback or names[1] and location(file, names[1])
		end
	end
	if fallback then
		return fallback
	end
	local file = m.module and data.module_file(m.module)
	return file and { file = file, line = 1, col = 0 } or nil
end

---Where an option is set, or else the closest place
---@param m Cryo.LoadedModule
---@param keys string[]
---@return Cryo.Location?
function M.option(m, keys)
	local sources = data.sources(m)
	for i = #sources, 1, -1 do
		local source = sources[i]
		local file = source.file and data.module_file(source.file)
		local root, text = nil, ""
		if file then
			root, text = parse(file)
		end
		local best, best_depth = nil, 0
		local function try(table_node)
			local node, depth = descend(table_node, keys, text)
			if depth > best_depth then
				best, best_depth = node, depth
			end
		end

		if root and source.top then
			-- the table given to `setup`, wherever it's written
			walk(root, function(node)
				local f = node:type() == "table_constructor" and fields(node, text)
				if f and f.modules then
					if f[m.name] then
						try(f[m.name].value)
					end
					return true
				end
			end)
		elseif root and source.by == "default" then
			walk(root, function(node)
				if
					node:type() == "assignment_statement"
					and vim.treesitter.get_node_text(node, text):match("^[%w_]+%.default_opts%s*=")
				then
					walk(node, function(n)
						if n:type() == "table_constructor" then
							try(n)
							return true
						end
					end)
					return true
				end
			end)
		elseif root then
			for _, spec in ipairs((specs(root, m.refs, text))) do
				if spec.fields.opts then
					try(spec.fields.opts.value)
				end
			end
		end
		if best then
			return location(file, best)
		end
	end
	return M.module(m)
end

---@param name string as in an error message, which shortens long paths to "...end/of/path.lua"
local function resolve_file(name)
	if name:sub(1, 3) ~= "..." then
		return vim.uv.fs_stat(name) and name or nil
	end
	local tail = name:match("^%.%.%.[^/]*(/.+)$")
	if tail then
		for _, file in ipairs(vim.api.nvim_get_runtime_file("**/" .. vim.fs.basename(tail), true)) do
			if vim.endswith(file, tail) then
				return file
			end
		end
	end
end

---The places an error came from, most relevant first
---@param entry Cryo.LogEntry
---@return Cryo.Location[]
function M.errors(entry)
	local res, seen = {}, {}
	local function add(file, line)
		local key = file .. ":" .. line
		if not seen[key] then
			seen[key] = true
			table.insert(res, { file = file, line = line, col = 0 })
		end
	end
	for name, line in entry.message:gmatch("([^%s:'\"]+%.lua):(%d+):") do
		local file = resolve_file(name)
		if file then
			add(file, tonumber(line))
		end
	end
	for _, frame in ipairs(entry.frames or {}) do
		if not frame.file:find("cryo/loader%.lua$") then
			add(frame.file, frame.line)
		end
	end
	return res
end

return M
