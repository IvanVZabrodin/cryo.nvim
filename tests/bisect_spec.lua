-- Turning modules off to find the one causing a problem
local S = dofile(vim.fs.dirname(vim.fs.abspath(arg[0])) .. "/sandbox.lua")
local OPTIONS, config, write, lua, keys, start, pane, has, open, notes =
	S.OPTIONS, S.config, S.write, S.lua, S.keys, S.start, S.pane, S.has, S.open, S.notes

write(
	config .. "/lua/options.lua",
	OPTIONS:format([[
		extra = { "acme/extra" },
		last = { "acme/pillow", dependencies = { "extra" } },
	]])
)
start() -- installs everything

test("safe mode: loads nothing", function()
	S.env.CRYO_SAFE = "1"
	start()
	S.env.CRYO_SAFE = nil
	eq(vim.NIL, lua("return _G.got"))
	open("modules")
	has("turned off by safe mode", pane())
	keys("q")
end)

test("bisect: finds the module, whatever else needs it", function()
	for _, culprit in ipairs({ "acme/base", "acme/pillow", "here" }) do
		start()
		lua("vim.cmd('Cryo bisect')")
		notes()
		lua("vim.cmd('Cryo bisect good')")
		has("Restart first", notes())
		local result
		for _ = 1, 8 do
			start()
			local off = lua("return require('cryo.loader').modules[...].enabled == false", culprit)
			lua("vim.cmd('Cryo bisect ' .. ...)", off and "good" or "bad")
			result = notes()
			if result:find("causes it") then
				break
			end
		end
		has(culprit:match("[^/]+$") == "pillow" and "last causes it" or culprit:match("[^/]+$") .. " causes it", result)
		eq(nil, vim.uv.fs_stat(S.box .. "/state/nvim/cryo/bisect.json"))
	end
end)

test("bisect: notices that it's none of them", function()
	start()
	lua("vim.cmd('Cryo bisect')")
	local result
	for _ = 1, 8 do
		start()
		lua("vim.cmd('Cryo bisect bad')")
		result = notes()
		if result:find("No single module") then
			break
		end
	end
	has("No single module causes it", result)
end)

S.finish()
