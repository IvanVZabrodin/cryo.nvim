-- What a single module spec means: its path, names, version and events
local M = {}

---Whether a path is an address git can use by itself, and not a repository on GitHub
---@param path string
---@return boolean
local function is_address(path) return path:find("^%w[%w+.-]*://") ~= nil or path:find("^[%w._-]+@[%w._-]+:.") ~= nil end

---Whether a module is a git repository rather than a Lua module: its path is an
---address or has exactly one /, as more would make it a path to a file
---@param path string
---@return boolean
function M.is_remote(path)
	if is_address(path) then
		return true
	end
	local _, slashes = path:gsub("/", "")
	return slashes == 1
end

---The part after the last /, which is also the folder a plugin is installed in
---@param path string
---@return string
function M.repo_name(path) return (path:match("([^/]+)$"):gsub("%.git$", "")) end

---@param path string
---@return string
function M.simple_name(path) return (M.repo_name(path):gsub("%.nvim$", "")) end

---What a repository's Lua module is probably called
---@param path string
---@return string[]
function M.likely_modnames(path) return { M.simple_name(path), M.repo_name(path) } end

---@param repo string the last part of a path
---@return string
function M.install_dir(repo) return vim.fn.stdpath("data") .. "/site/pack/core/opt/" .. repo end

---@param spec Cryo.Spec | string
---@return Cryo.Spec
function M.normalize(spec) return type(spec) == "table" and spec or { path = spec } end

---@param spec Cryo.Spec
---@return string? path nil if it has none
---@return string? written the same as it's written in the spec
function M.path(spec)
	local written = spec[1] or spec.path
	if type(written) == "table" then
		written = written[1]
	end
	if type(written) ~= "string" or not written:find("[^/]") then
		return nil
	end
	local path = written
	if is_address(path) then
		path = path:gsub("/+$", "")
		-- so that it's the same module as one mentioned the short way
		local short = path:match("^https?://github%.com/([^/]+/[^/]+)$")
		path = short and short:gsub("%.git$", "") or path
	end
	return path, written
end

---@param value any what was given for a field that takes a list
---@return any[] list as a single one may also be given by itself
function M.list(value)
	if value == nil then
		return {}
	end
	return type(value) == "table" and value or { value }
end

---What other fields have to be, as anything else would only fail later on
local TYPES = {
	opts = "table",
	default_opts = "table",
	priority = "number",
	commit = "string",
	tag = "string",
	branch = "string",
	confmerge = "function",
}

---Takes out the fields that can't be used
---@param spec Cryo.Spec | Cryo.Module
---@return string[] problems a line for each of them
function M.clean(spec)
	local problems = {}
	for field, wanted in vim.spairs(TYPES) do
		if spec[field] ~= nil and type(spec[field]) ~= wanted then
			table.insert(problems, ("`%s` has to be a %s, not a %s"):format(field, wanted, type(spec[field])))
			spec[field] = nil
		end
	end
	return problems
end

---@param spec Cryo.Spec
---@return boolean
function M.is_enabled(spec) return spec.enabled ~= false end

---The spec for vim.pack
---@param path string
---@param version (string | vim.VersionRange)? a branch, tag, commit or range
---@return vim.pack.Spec
function M.pack_spec(path, version)
	return { src = is_address(path) and path or "https://github.com/" .. path, version = version }
end

---Fields saying which version of a plugin to use, the most exact first
M.VERSION_FIELDS = { "commit", "tag", "version", "branch" }

---@param fields table<string, any>
---@return (string | vim.VersionRange)? version for vim.pack, nil for the default branch
---@return string? label how to call it
---@return string? err
function M.version(fields)
	for _, field in ipairs(M.VERSION_FIELDS) do
		local value = fields[field]
		if value ~= nil then
			local label = field .. " " .. (field == "commit" and value:sub(1, 12) or tostring(value))
			if field ~= "version" or type(value) == "table" then
				return value, label
			end
			local ok, range = pcall(vim.version.range, value)
			if not ok or not range then
				return nil, nil, ("`%s` is not a version range"):format(value)
			end
			return range, label
		end
	end
end

---Requires the first of these modules that exists
---@param names string[] | string
---@return boolean found
---@return any module
---@return string name
---@return string? err set if a module exists but failed to load
function M.attempt_load(names)
	if type(names) == "string" then
		names = { names }
	end
	local err
	for _, name in ipairs(names) do
		local ok, mod = pcall(require, name)
		if ok then
			return true, mod, name
		end
		if not tostring(mod):find("module '" .. name .. "' not found", 1, true) then
			err = err or tostring(mod)
		end
	end
	return false, nil, "", err
end

---Follows names until there's nothing left to follow
---@param name string a name or path
---@param names table<string, string>
---@return string path
function M.resolve(name, names)
	-- a module may be named like its path, or like the path of another one
	local seen = {}
	while names[name] and not seen[name] do
		seen[name] = true
		name = names[name]
	end
	return name
end

---How each kind of event is written after `normalize_event`
---@type table<Cryo.EventType, fun(name: string, names: table<string, string>): string>
local WRITTEN = {
	aucmd = function(name) return name end,
	ft = function(name) return "FileType " .. name end,
	cmd = function(name) return ":" .. name:gsub("^:", "") end,
	onload = function(name, names) return "after " .. M.resolve(name, names) end,
}

---Whether Neovim would accept these, as it raises an error if not
---@type table<Cryo.EventType, fun(name: string): boolean>
local VALID = {
	aucmd = function(name)
		-- `exists` also takes several with commas between them, which can't be used
		local event = name:match("^%S+") or ""
		return event:find("^%a+$") ~= nil and vim.fn.exists("##" .. event) == 1
	end,
	cmd = function(name) return name:find("^:?%u%w*$") ~= nil end,
}

---Turns the ways to write an event into one, a string that is one of
---
--- - `"Event"` or `"Event pattern"`, for autocommands
--- - `":Command"`, for a user command
--- - `"after path"`, for when another module has loaded
---@param event Cryo.Event
---@param names table<string, string>
---@param modules table<string, Cryo.LoadedModule>
---@return string[]? events nil if it isn't valid
function M.normalize_event(event, names, modules)
	local kind, what
	if type(event) == "table" then
		kind, what = event[1], event[2]
	elseif type(event) == "string" then
		what = event
		if vim.fn.exists("##" .. (event:match("^%S+") or "")) == 1 then
			kind = "aucmd"
		elseif modules[M.resolve(event, names)] then
			kind = "onload"
		else
			kind = "cmd"
		end
	end

	local write = WRITTEN[kind]
	if not write then
		return nil
	end
	local res = {}
	for _, name in ipairs(type(what) == "table" and what or { what }) do
		if type(name) ~= "string" or name == "" or VALID[kind] and not VALID[kind](name) then
			return nil
		end
		table.insert(res, write(name, names))
	end
	return #res > 0 and res or nil
end

return M
