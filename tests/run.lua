-- Runs every tests/*_spec.lua, or only those given:
--     nvim --clean --headless -l tests/run.lua [spec...]
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))
vim.opt.rtp:prepend(root)
vim.o.columns, vim.o.lines = 120, 40

local passed, failed = 0, 0

function _G.test(name, fn)
	local ok, err = xpcall(fn, debug.traceback)
	if ok then
		passed = passed + 1
	else
		failed = failed + 1
		io.write("FAIL  ", name, "\n      ", (tostring(err):gsub("\n", "\n      ")), "\n")
	end
end

function _G.eq(expected, actual)
	if not vim.deep_equal(expected, actual) then
		error(("expected %s\ngot %s"):format(vim.inspect(expected), vim.inspect(actual)), 2)
	end
end

---The text of `Cryo.UI.Line`s
function _G.text(lines)
	return vim.tbl_map(function(line)
		local parts = {}
		for i, span in ipairs(line) do
			parts[i] = span[1]
		end
		return table.concat(parts)
	end, lines)
end

local specs = #arg > 0 and { unpack(arg) } or vim.fn.glob(root .. "/tests/*_spec.lua", true, true)
for _, spec in ipairs(specs) do
	dofile(spec)
end
io.write(("%d passed, %d failed\n"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
