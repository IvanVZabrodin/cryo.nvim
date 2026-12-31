-- Plugins that are in a folder of the user's own, which `:packadd` can't add
local M = {}

---Puts a folder on the runtime path
---@param dir string
---@return string? err
function M.add(dir)
	local stat = vim.uv.fs_stat(dir)
	if not stat or stat.type ~= "directory" then
		return dir .. " is not a folder"
	end
	local paths = vim.opt.runtimepath:get()
	if vim.list_contains(paths, dir) then
		return
	end
	-- behind the config, but before what comes with Neovim
	local at = #paths + 1
	for i, path in ipairs(paths) do
		if vim.fs.normalize(path) == vim.fs.normalize(vim.env.VIMRUNTIME) then
			at = i
			break
		end
	end
	table.insert(paths, at, dir)
	if vim.uv.fs_stat(dir .. "/after") then
		table.insert(paths, dir .. "/after")
	end
	vim.opt.runtimepath = paths
end

local function source(dir, pattern)
	for _, file in ipairs(vim.fn.globpath(vim.fn.escape(dir, ","), pattern, false, true)) do
		vim.cmd.source({ file, magic = { file = false } })
	end
end

---Runs the scripts in a folder that was added, like `:packadd` does
---@param dir string
function M.source(dir)
	source(dir, "plugin/**/*.{vim,lua}")
	if vim.g.did_load_filetypes == 1 then
		vim.cmd("augroup filetypedetect")
		local ok, err = pcall(source, dir, "ftdetect/*.{vim,lua}")
		vim.cmd("augroup END")
		if not ok then
			error(err, 0)
		end
	end
	-- until then, Neovim still gets to these by itself
	if vim.v.vim_did_enter == 1 then
		source(dir .. "/after", "plugin/**/*.{vim,lua}")
	end
end

return M
