-- Checks for updates in the background. Applying them is left to vim.pack.
local M = {}

local loader = require("cryo.loader")
local log = require("cryo.log")
local spec = require("cryo.spec")

---@class Cryo.PackState
---@field status "checking" | "current" | "behind" | "pinned" | "error"
---@field commits Cryo.Commit[]? new ones, latest first
---@field back integer? how many installed commits the target doesn't have
---@field head string? hash of what is installed
---@field target string? hash of what an update would install
---@field error string?

---@class Cryo.Commit
---@field hash string
---@field date string
---@field subject string

---@type table<string, Cryo.PackState> by plugin name
M.states = {}

local PARALLEL = 8
local TIMEOUT = 60000

---@class Cryo.Pack
---@field name string
---@field path string
---@field rev string
---@field src string
---@field version (string | vim.VersionRange)?
---@field follows string which version it's kept at, to be shown
---@field fixed boolean whether that only changes when the user changes it
---@field pin boolean whether to leave it alone, see `why_pinned`
---@field module Cryo.LoadedModule? nil if it isn't a module
---@field used boolean whether it's a module, or was added with `vim.pack.add` by something else

---@return Cryo.Pack[]
function M.list()
	local by_name = {}
	for path, m in pairs(loader.modules) do
		if not m.clash and (m.dir or spec.is_remote(path)) then
			by_name[spec.repo_name(path)] = m
		end
	end
	local res = {}
	for _, pack in ipairs(vim.pack.get(nil, { info = false })) do
		local m, version = by_name[pack.spec.name], pack.spec.version
		table.insert(res, {
			name = pack.spec.name,
			path = pack.path,
			rev = pack.rev,
			src = pack.spec.src,
			version = version,
			follows = m and m.follows or version and tostring(version) or "default branch",
			fixed = m ~= nil and m.fixed == true or type(version) == "table",
			pin = m ~= nil and (m.pin == true or m.dir ~= nil),
			module = m,
			-- cryo itself, for example
			used = m ~= nil or pack.active,
		})
	end
	table.sort(res, function(a, b) return a.name:lower() < b.name:lower() end)
	return res
end

---@param pack Cryo.Pack
---@return string
function M.why_pinned(pack)
	local dir = pack.module and pack.module.dir
	return dir and "is loaded from " .. vim.fn.fnamemodify(dir, ":~") or "is pinned"
end

---@param args string[]
---@param cwd string
---@param callback fun(out: string?, err: string?)
local function git(args, cwd, callback)
	local ok, err = pcall(
		vim.system,
		vim.list_extend({ "git" }, args),
		{
			cwd = cwd,
			text = true,
			timeout = TIMEOUT,
			-- never wait for a password nobody can type
			env = { GIT_TERMINAL_PROMPT = "0", GIT_SSH_COMMAND = "ssh -o BatchMode=yes" },
		},
		vim.schedule_wrap(function(res)
			if res.code == 0 then
				callback(vim.trim(res.stdout or ""))
			else
				callback(
					nil,
					vim.trim(res.stderr or "") ~= "" and vim.trim(res.stderr) or "git failed or took too long"
				)
			end
		end)
	)
	if not ok then
		callback(nil, tostring(err))
	end
end

---@param tags string one per line
---@param range vim.VersionRange
---@return string? tag the latest version in the range, chosen like vim.pack does
local function latest(tags, range)
	local best, best_version
	for tag in tags:gmatch("[^\n]+") do
		local version = vim.version.parse(tag)
		if version and range:has(version) and (not best_version or version > best_version) then
			best, best_version = tag, version
		end
	end
	return best
end

---@param pack Cryo.Pack
---@param fetch boolean
---@param done fun()
local function check(pack, fetch, done)
	local function finish(state)
		M.states[pack.name] = state
		done()
	end
	local function compare(target)
		git({ "rev-parse", "HEAD", target .. "^{commit}" }, pack.path, function(out, err)
			if not out then
				return finish({ status = "error", error = err })
			end
			local head, wanted = out:match("(%x+)%s+(%x+)")
			if head == wanted then
				return finish({ status = "current", head = head, target = wanted })
			end
			-- < is only in what's installed, and > only in the target
			local format = "--format=%m%x09%H%x09%cs%x09%s"
			git({ "log", "--left-right", format, head .. "..." .. wanted }, pack.path, function(list, log_err)
				if not list then
					return finish({ status = "error", error = log_err })
				end
				local commits, back = {}, 0
				for side, hash, date, subject in list:gmatch("([<>])\t([^\t\n]+)\t([^\t\n]+)\t([^\n]*)") do
					if side == ">" then
						table.insert(commits, { hash = hash, date = date, subject = subject })
					else
						back = back + 1
					end
				end
				finish({ status = "behind", commits = commits, back = back, head = head, target = wanted })
			end)
		end)
	end
	local function find_target()
		if not pack.version then
			return compare("origin/HEAD")
		elseif type(pack.version) == "table" then
			return git({ "tag", "--list" }, pack.path, function(tags, err)
				local tag = tags and latest(tags, pack.version)
				if not tag then
					return finish({ status = "error", error = err or ("no tag fits " .. pack.follows) })
				end
				compare(tag)
			end)
		end
		-- a branch if there is one, or else a tag or commit
		git(
			{ "rev-parse", "--verify", "--quiet", "origin/" .. pack.version },
			pack.path,
			function(out) compare(out and "origin/" .. pack.version or pack.version) end
		)
	end

	if not fetch then
		return find_target()
	end
	git({ "-c", "gc.auto=0", "fetch", "--quiet", "--tags", "--force", "origin" }, pack.path, function(out, err)
		if not out then
			return finish({ status = "error", error = err })
		end
		find_target()
	end)
end

---@type fun()[]
local waiting = {}

---Downloads what's new, without changing any plugin
---@param packs Cryo.Pack[]
---@param on_change fun() called after each one
---@param fetch boolean? default true
---@param on_done fun()? called once nothing is being checked anymore
function M.check(packs, on_change, fetch, on_done)
	local queue = {}
	for _, pack in ipairs(packs) do
		if pack.pin then
			M.states[pack.name] = { status = "pinned" }
		elseif not (M.states[pack.name] and M.states[pack.name].status == "checking") then
			M.states[pack.name] = { status = "checking" }
			table.insert(queue, pack)
		end
	end
	table.insert(waiting, on_done)
	local function finished()
		if M.checking() == 0 then
			local callbacks = waiting
			waiting = {}
			for _, callback in ipairs(callbacks) do
				callback()
			end
		end
	end
	local function next_one()
		local pack = table.remove(queue, 1)
		if pack then
			check(pack, fetch ~= false, function()
				on_change()
				next_one()
				finished()
			end)
		end
	end
	for _ = 1, PARALLEL do
		next_one()
	end
	on_change()
	finished()
end

---@return integer
function M.checking()
	local n = 0
	for _, state in pairs(M.states) do
		n = n + (state.status == "checking" and 1 or 0)
	end
	return n
end

---What an update would do
---@param pack Cryo.Pack
---@return string? nil if there is none
function M.describe(pack)
	local state = M.states[pack.name]
	if not state or state.status ~= "behind" then
		return nil
	end
	local new, back = #state.commits, state.back
	if back == 0 then
		return ("%d new commit%s"):format(new, new == 1 and "" or "s")
	elseif not pack.fixed then
		return "history rewritten"
	elseif new == 0 then
		return ("goes %d commit%s back"):format(back, back == 1 and "" or "s")
	end
	return "switches to " .. pack.follows
end

---Runs vim.pack.update
---@param packs Cryo.Pack[]
---@param opts table
---@return table<string, boolean> changed by plugin name
---@return string? err
local function apply(packs, opts)
	local changed = {}
	local id = vim.api.nvim_create_autocmd("PackChanged", {
		callback = function(ev) changed[ev.data.spec.name] = true end,
	})
	local names = vim.tbl_map(function(pack) return pack.name end, packs)
	local ok, err = pcall(vim.pack.update, names, vim.tbl_extend("error", { force = true }, opts))
	vim.api.nvim_del_autocmd(id)
	return changed, not ok and tostring(err) or nil
end

---Moves plugins to the version found by the last check
---@param packs Cryo.Pack[]
---@param on_change fun()
---@return string? err
function M.update(packs, on_change)
	-- offline, so that exactly what was shown is what gets installed
	local changed, err = apply(packs, { offline = true })
	local missed = {}
	for _, pack in ipairs(packs) do
		local state = M.states[pack.name]
		if changed[pack.name] then
			-- the old one is written down to be able to go back, by setting `commit` to it
			local message = ("updated from %s to %s"):format(state.head, state.target)
			log.add(message, pack.module and pack.module.path or pack.name)
		else
			table.insert(missed, pack.name)
		end
	end
	if not err and #missed > 0 then
		err = "could not update " .. table.concat(missed, ", ") .. ", see :messages"
	end
	M.check(packs, on_change, false)
	return err
end

---Moves plugins to the versions in the lockfile
---@param packs Cryo.Pack[]
---@return string[] names of those that changed
---@return string? err
function M.restore(packs)
	local changed, err = apply(packs, { target = "lockfile" })
	local names = vim.tbl_keys(changed)
	table.sort(names)
	for _, pack in ipairs(packs) do
		if changed[pack.name] then
			M.states[pack.name] = nil
			log.add("restored to " .. pack.rev, pack.module and pack.module.path or pack.name)
		end
	end
	return names, err
end

---The changes in a commit, or everything an update would change
---@param pack Cryo.Pack
---@param commit Cryo.Commit?
---@param callback fun(text: string?, err: string?)
function M.diff(pack, commit, callback)
	local state = M.states[pack.name]
	local args = commit and { "show", commit.hash } or { "diff", state.head, state.target }
	git(vim.list_extend(args, { "--stat", "--patch", "--no-color", "--no-ext-diff" }), pack.path, callback)
end

---What comes before "/commit/" on hosts that have such pages, by a part of their name
local PAGES = { github = "", gitlab = "/-", codeberg = "", gitea = "", forgejo = "" }

---A web page about a plugin, an update to it, or a commit. Only about the plugin if
---nothing else is known about its host.
---@param pack Cryo.Pack
---@param commit Cryo.Commit?
---@return string
function M.url(pack, commit)
	local url = pack.src:gsub("/+$", ""):gsub("%.git$", "")
	-- addresses for SSH, whose port says nothing about the website
	url = url:gsub("^ssh://", ""):gsub("^[%w._-]+@([%w._-]+):%d+/", "https://%1/")
	url = url:gsub("^[%w._-]+@([%w._-]+)[:/]", "https://%1/")
	local host = (url:match("^https?://([^/]+)") or ""):lower()
	local pages
	for part, before in pairs(PAGES) do
		pages = host:find(part, 1, true) and before or pages
	end
	if not pages then
		return url
	end
	url = url .. pages
	local state = M.states[pack.name]
	if commit then
		return url .. "/commit/" .. commit.hash
	elseif state and state.status == "behind" then
		return ("%s/compare/%s...%s"):format(url, state.head, state.target)
	end
	return url:sub(1, #url - #pages)
end

---@param pack Cryo.Pack
---@return string? err
function M.remove(pack)
	local ok, err = pcall(vim.pack.del, { pack.name })
	if ok then
		M.states[pack.name] = nil
	end
	return not ok and tostring(err) or nil
end

return M
