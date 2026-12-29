-- Files that are kept between sessions
local M = {}

---@param name string
---@return string path
function M.path(name) return vim.fn.stdpath("state") .. "/cryo/" .. name end

---@param path string
---@return table? nil if there is no such file, or it's broken
function M.read(path)
	local file = io.open(path, "r")
	if not file then
		return nil
	end
	local ok, res = pcall(vim.json.decode, file:read("*a"))
	file:close()
	return ok and type(res) == "table" and res or nil
end

---Replaces a file as a whole, so that no other instance can read half of it
---@param path string
---@param text string
---@return string? err
function M.write(path, text)
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	-- a unique name, as several instances may write at once
	local temp = ("%s.%d"):format(path, vim.uv.os_getpid())
	local file, err = io.open(temp, "w")
	if not file then
		return err
	end
	file:write(text)
	file:close()
	local ok, rename_err = vim.uv.fs_rename(temp, path)
	return not ok and rename_err or nil
end

return M
