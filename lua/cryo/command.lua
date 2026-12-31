-- The `:Cryo` command
local M = {}

local loader = require("cryo.loader")
local spec = require("cryo.spec")

local commands = {}

for _, tab in ipairs({ "modules", "tree", "profile", "events", "log", "updates", "health" }) do
	commands[tab] = function() require("cryo.manager").open(tab) end
end

---@param names string[]
function commands.load(names)
	local problems = loader.start(names)
	if #problems > 0 then
		vim.notify(table.concat(problems, "\n"), vim.log.levels.WARN)
	end
end

---@param events string[]
function commands.emit(events)
	local whole = table.concat(events, " ")
	if events[1] == "User" or loader.events[whole] then
		events = { whole } -- "User Foo" is a single event
	end
	local count = 0
	for _, event in ipairs(events) do
		if loader.events[event] then
			count = count + loader.emit(event)
		else
			vim.notify("no modules wait for " .. event, vim.log.levels.WARN)
		end
	end
	vim.notify(("loaded %d module%s from emit"):format(count, count == 1 and "" or "s"), vim.log.levels.INFO)
end

function commands.debug() vim.print(loader.modules) end

---The installed plugins with these names, or all of them
---@param names string[] of plugins or modules
---@return Cryo.Pack[]? nil if one isn't installed
local function select_packs(names)
	local all = require("cryo.manager.pack").list()
	if #names == 0 then
		return all
	end
	local res = {}
	for _, name in ipairs(names) do
		local path = loader.resolve(name)
		local found = vim.iter(all):find(function(p) return p.name == name or p.module and p.module.path == path end)
		if not found then
			vim.notify(name .. " is not an installed plugin", vim.log.levels.ERROR)
			return nil
		end
		table.insert(res, found)
	end
	return res
end

---Redraws the updates tab, if that is what's open
local function refresh()
	local manager = package.loaded["cryo.manager"]
	local app = manager and manager.current()
	if app and app.view.id == "updates" then
		app:switch("updates")
	end
end

---@param packs Cryo.Pack[]
---@param done fun(behind: Cryo.Pack[], lines: string[], failed: boolean) with a line for each that isn't up to date
local function check(packs, done)
	local pack = require("cryo.manager.pack")
	vim.notify(("checking %d plugin%s"):format(#packs, #packs == 1 and "" or "s"))
	pack.check(packs, function() end, true, function()
		local behind, lines, failed = {}, {}, false
		for _, p in ipairs(packs) do
			local state = pack.states[p.name] or {}
			if state.status == "behind" then
				table.insert(behind, p)
				table.insert(lines, ("%s: %s"):format(p.name, pack.describe(p)))
			elseif state.status == "error" then
				failed = true
				table.insert(lines, ("%s: %s"):format(p.name, state.error))
			end
		end
		done(behind, lines, failed)
		refresh()
	end)
end

---@param names string[]
function commands.check(names)
	local packs = select_packs(names)
	if packs then
		check(
			packs,
			function(_, lines, failed)
				vim.notify(
					#lines == 0 and "everything is up to date" or table.concat(lines, "\n"),
					failed and vim.log.levels.WARN or vim.log.levels.INFO
				)
			end
		)
	end
end

---@param names string[]
function commands.update(names)
	local packs = select_packs(names)
	if not packs then
		return
	end
	for _, p in ipairs(#names > 0 and packs or {}) do
		if p.pin then
			local why = require("cryo.manager.pack").why_pinned(p)
			vim.notify(("%s %s, so it isn't updated"):format(p.name, why), vim.log.levels.WARN)
		end
	end
	check(packs, function(behind, lines, failed)
		local err
		if #behind > 0 then
			err = require("cryo.manager.pack").update(behind, function() end)
			table.insert(lines, "Restart to use the new versions. The old ones are in `:Cryo log`.")
		elseif not failed then
			table.insert(lines, "nothing to update")
		end
		table.insert(lines, err)
		vim.notify(table.concat(lines, "\n"), (err or failed) and vim.log.levels.ERROR or vim.log.levels.INFO)
	end)
end

---@param names string[]
function commands.restore(names)
	local packs = select_packs(names)
	if packs then
		local changed, err = require("cryo.manager.pack").restore(packs)
		if err then
			vim.notify(err, vim.log.levels.ERROR)
		elseif #changed == 0 then
			vim.notify("everything is already as in the lockfile")
		else
			vim.notify("restored " .. table.concat(changed, ", ") .. ". Restart to use them.")
		end
		refresh()
	end
end

function commands.clean()
	local why = loader.incomplete()
	if why then
		return vim.notify("nothing is deleted: " .. why, vim.log.levels.WARN)
	end
	local pack = require("cryo.manager.pack")
	local unused = vim.tbl_filter(function(p) return not p.used end, pack.list())
	if #unused == 0 then
		return vim.notify("every installed plugin is used")
	end
	local names = vim.tbl_map(function(p) return p.name end, unused)
	local question = "Nothing uses these plugins:\n\n" .. table.concat(names, "\n") .. "\n\nDelete them?"
	if vim.fn.confirm(question, "&Yes\n&No", 2, "Question") ~= 1 then
		return
	end
	for _, p in ipairs(unused) do
		local err = pack.remove(p)
		if err then
			vim.notify(err, vim.log.levels.ERROR)
		end
	end
	refresh()
end

---@param names string[]
function commands.build(names)
	local build = require("cryo.build")
	if #names == 0 and next(build.unfinished()) == nil then
		return vim.notify("no builds are unfinished. Name a plugin to build it again.")
	end
	-- those in a folder of the user's own aren't installed
	local list, installed = {}, {}
	for _, name in ipairs(#names > 0 and names or vim.tbl_keys(build.unfinished())) do
		local m = loader.modules[loader.resolve(name)]
		if m and m.dir then
			table.insert(list, spec.repo_name(m.path))
		else
			table.insert(installed, name)
		end
	end
	local packs = #installed == 0 and {} or select_packs(installed)
	if packs then
		vim.list_extend(list, vim.tbl_map(function(p) return p.name end, packs))
		build.run(list, function(failed, built)
			if built > 0 then
				vim.notify(("built %d plugin%s"):format(built, built == 1 and "" or "s"))
			elseif failed == 0 then
				vim.notify("nothing to build, as these have no `build`", vim.log.levels.WARN)
			end
		end)
	end
end

---@param args string[]
function commands.bisect(args)
	local bisect = require("cryo.bisect")
	local action, state = args[1], bisect.read()
	if action == "good" or action == "bad" then
		vim.notify(bisect.answer(action == "good"))
	elseif action == "stop" then
		bisect.stop()
		vim.notify("stopped. Everything is on again after a restart.")
	elseif action then
		vim.notify("expected good, bad or stop, not " .. action, vim.log.levels.WARN)
	else
		vim.notify(state and bisect.describe(state) or bisect.start())
	end
end

local function plugins()
	return vim.tbl_map(function(p) return p.name end, require("cryo.manager.pack").list())
end

---What can follow a subcommand
---@type table<string, fun(): string[]>
local arguments = {
	load = function()
		return vim.tbl_map(function(m) return m.name end, vim.tbl_values(loader.modules))
	end,
	emit = function() return vim.tbl_keys(loader.events) end,
	check = plugins,
	update = plugins,
	restore = plugins,
	build = function()
		local res = plugins()
		for path, m in pairs(loader.modules) do
			if m.dir and not vim.list_contains(res, spec.repo_name(path)) then
				table.insert(res, spec.repo_name(path))
			end
		end
		return res
	end,
	bisect = function() return { "good", "bad", "stop" } end,
}

local function complete(lead, cmdline)
	local words = vim.split(cmdline, "%s+", { trimempty = true })
	local first = #words <= 1 or (#words == 2 and lead ~= "")
	local candidates = first and vim.tbl_keys(commands) or arguments[words[2]] and arguments[words[2]]() or {}
	candidates = vim.tbl_filter(function(word) return vim.startswith(word, lead) end, candidates)
	table.sort(candidates)
	return candidates
end

function M.setup()
	vim.api.nvim_create_user_command("Cryo", function(args)
		local name = args.fargs[1]
		if not name then
			require("cryo.manager").open()
		elseif commands[name] then
			commands[name](vim.list_slice(args.fargs, 2))
		else
			vim.notify("unknown Cryo command: " .. name, vim.log.levels.WARN)
		end
	end, { nargs = "*", complete = complete })
end

return M
