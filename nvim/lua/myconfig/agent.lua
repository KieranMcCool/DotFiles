-- Agent-agnostic helpers for the coding agent of a `dev` tmux session (bin/dev).
--
-- The agent (claude, codex, ...) runs in the session's agent pane (window 1), the main nvim in
-- window 2. These helpers find and focus those panes, and tell which agent runs there, so editor
-- integrations (plugins/claude.lua, myconfig/agent_paste.lua) don't each rebuild the tmux lookup.
--
-- Contract with bin/dev / bin/dev-persist:
--   session env     DEV_NVIM_SOCKET = the --listen socket of the session's main nvim
--   session option  @dev_agent_pane = pane id of the agent pane (re-derived after a restore)
--   session option  @dev_agent = name of the configured agent command (claude, codex, ...)
--   pane option     @dev_role = agent | shell | editor | <role>
--
-- agent_kind() says what actually runs in the agent pane by walking the pane's process tree
-- (/proc comm + argv), so an npm-installed codex (`node .../codex.js` -> native child) or a
-- node-based claude is still recognised although tmux reports `node` as the pane command.
--
-- The session is resolved through $TMUX_PANE (this nvim's own pane), not $DEV_SESSION, so a
-- session renamed with prefix $ still works.
--
-- Outside tmux (or in a non-dev session) agent_pane() is nil and focus_agent() only notifies.
-- WSL2: same as native Linux (plain tmux calls).
local M = {}

local function in_tmux()
  return (vim.env.TMUX or "") ~= "" and (vim.env.TMUX_PANE or "") ~= ""
end

-- Run tmux synchronously; trimmed stdout on success, else nil.
local function tmux(args)
  if not in_tmux() then
    return nil
  end
  local ok, res = pcall(function()
    return vim.system(vim.list_extend({ "tmux" }, args), { text = true }):wait(2000)
  end)
  if not ok or not res or res.code ~= 0 then
    return nil
  end
  local out = vim.trim(res.stdout or "")
  return out ~= "" and out or nil
end

--- True in the main nvim of a dev session (the one dev-nvim / dev-persist start on
--- $DEV_NVIM_SOCKET), or anywhere with NVIM_AGENT_BRIDGE=1.
function M.is_main_nvim()
  if vim.env.NVIM_AGENT_BRIDGE == "1" then
    return true
  end
  local sock = vim.env.DEV_NVIM_SOCKET or ""
  return sock ~= "" and vim.v.servername == sock
end

--- Pane id of the session's agent pane, or nil (not in tmux / no agent pane / pane gone).
function M.agent_pane()
  if not in_tmux() then
    return nil
  end
  local p = tmux({ "show-options", "-qv", "-t", vim.env.TMUX_PANE, "@dev_agent_pane" })
  if p and tmux({ "display-message", "-p", "-t", p, "#{pane_id}" }) == p then
    return p
  end
  -- Option missing or stale: look for a pane with @dev_role=agent in this session.
  local list = tmux({ "list-panes", "-s", "-t", vim.env.TMUX_PANE, "-F", "#{@dev_role} #{pane_id}" })
  for line in (list or ""):gmatch("[^\n]+") do
    local role, id = line:match("^(%S+) (%%%d+)$")
    if role == "agent" then
      return id
    end
  end
  return nil
end

--- One lookup of PANE's state: { pid, bracketed = "1"|"0"|"", cwd, configured } or nil.
--- bracketed: whether the program in the pane enabled bracketed paste; configured: the
--- session's @dev_agent ("" if unset).
function M.pane_info(pane)
  pane = pane or M.agent_pane()
  if not pane then
    return nil
  end
  local out = tmux({
    "display-message",
    "-p",
    "-t",
    pane,
    "#{pane_pid}\t#{bracket_paste_flag}\t#{pane_current_path}\t#{@dev_agent}",
  })
  local f = vim.split(out or "", "\t", { plain = true })
  local pid = tonumber(f[1])
  if not pid then
    return nil
  end
  return { pid = pid, bracketed = f[2] or "", cwd = f[3] or "", configured = f[4] or "" }
end

local function read_file(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local data = fd:read("*a")
  fd:close()
  return data
end

local function basename_noext(p)
  local b = ((p or ""):match("([^/]+)$") or ""):gsub("%.js$", ""):gsub("%.exe$", "")
  return b
end

-- Names PID is known by: its comm, its argv[0] basename, and for interpreters
-- (node, bun, deno, python) the script name, without .js/.exe.
local function proc_names(pid)
  local names = {}
  local comm = read_file("/proc/" .. pid .. "/comm")
  if comm then
    names[#names + 1] = vim.trim(comm)
  else
    local ok, info = pcall(vim.api.nvim_get_proc, pid)
    if ok and info and info.name then
      names[#names + 1] = info.name
    end
  end
  local argv = vim.split(read_file("/proc/" .. pid .. "/cmdline") or "", "\0", { plain = true })
  local a0 = basename_noext(argv[1])
  if a0 ~= "" then
    names[#names + 1] = a0
  end
  if a0:match("^node") or a0 == "bun" or a0 == "deno" or a0:match("^python") then
    names[#names + 1] = basename_noext(argv[2])
  end
  return names
end

--- Which known agent runs in PANE (default: the agent pane): the first of NAMES (default
--- claude, codex and vim.g.agent_paste_agents) found in the pane's process tree, shallowest
--- process first (so claude's own child processes never outrank it). nil when none.
function M.agent_kind(pane, names)
  local info = M.pane_info(pane)
  if not info then
    return nil
  end
  local want = {}
  for _, n in ipairs(names or vim.list_extend({ "claude", "codex" }, vim.g.agent_paste_agents or {})) do
    want[n] = true
  end
  local queue, seen, head = { info.pid }, 0, 1
  local depth = { [info.pid] = 0 }
  while head <= #queue and seen < 64 do
    local pid = queue[head]
    head, seen = head + 1, seen + 1
    for _, n in ipairs(proc_names(pid)) do
      if want[n] then
        return n
      end
    end
    if depth[pid] < 4 then
      local ok, kids = pcall(vim.api.nvim_get_proc_children, pid)
      for _, k in ipairs(ok and kids or {}) do
        depth[k] = depth[pid] + 1
        queue[#queue + 1] = k
      end
    end
  end
  return nil
end

--- Switch the session to PANE's window and select PANE (async; never blocks nvim).
function M.focus_pane(pane)
  if not pane or not in_tmux() then
    return false
  end
  -- ";" as its own argv element is tmux's command separator.
  vim.system({ "tmux", "select-window", "-t", pane, ";", "select-pane", "-t", pane })
  return true
end

--- Focus the agent pane. opts.quiet: no notification when there is none.
function M.focus_agent(opts)
  local p = M.agent_pane()
  if p then
    return M.focus_pane(p)
  end
  if not (opts and opts.quiet) then
    vim.notify("agent: no agent pane (not in a dev tmux session)", vim.log.levels.WARN)
  end
  return false
end

--- Focus this nvim's own tmux pane (and window).
function M.focus_editor()
  if not in_tmux() then
    return false
  end
  return M.focus_pane(vim.env.TMUX_PANE)
end

return M
