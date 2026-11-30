-- Agent-agnostic helpers for the coding agent of a `dev` tmux session (bin/dev).
--
-- The agent (claude, codex, ...) runs in the session's agent pane (window 1), the main nvim in
-- window 2. These helpers find and focus those panes so editor integrations (plugins/claude.lua,
-- and #21's codex bridge) don't each rebuild the tmux lookup.
--
-- Contract with bin/dev / bin/dev-persist:
--   session env     DEV_NVIM_SOCKET = the --listen socket of the session's main nvim
--   session option  @dev_agent_pane = pane id of the agent pane (re-derived after a restore)
--   pane option     @dev_role = agent | shell | editor | <role>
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
