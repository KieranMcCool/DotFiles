-- Paste bridge to a terminal agent (Codex CLI, ...) in the dev session's agent pane, and the
-- router behind <leader>as / <leader>ab (keys in plugins/claude.lua).
--
-- Codex has no IDE protocol like claudecode.nvim's, so nvim pastes context into its composer:
--   x  <leader>as  "a.py:3-4" + the selected code in a fenced block (filetype as the info string)
--   n  <leader>as  in nvim-tree: the file under the cursor, or all marked files/dirs (dirs end "/")
--   n  <leader>ab  the current file's path
-- Paths are relative to the agent pane's cwd (where codex runs), absolute outside it, and
-- quoted when they contain whitespace. Nothing is submitted: the text lands in codex's input,
-- the agent pane gets focus, and you type the question and press Enter. Codex reads files with
-- its own tools; edits it makes reload in nvim when you switch back (autoread + tmux focus
-- events), so there is no diff review here (<leader>aa/ad are Claude-only).
--
-- Routing (same keys for both agents), in order:
--   1. vim.g.agent_bridge = "claude" | "paste" forces a transport (nil = automatic)
--   2. no agent pane (not in a dev tmux session)  -> Claude (claudecode.nvim, unchanged)
--   3. claude runs in the agent pane              -> Claude
--      a paste agent runs there (vim.g.agent_paste_agents, default { "codex" }) -> paste
--   4. nothing known runs there: if the session's agent (@dev_agent, set by bin/dev) is a paste
--      agent, warn "codex is not running" and focus the pane (never paste into a shell);
--      otherwise Claude (it queues the mention while claude starts).
--
-- Transport: tmux load-buffer + paste-buffer -p into @dev_agent_pane. -p makes it a bracketed
-- paste, so newlines in the text are pasted, never pressed as Enter; multi-line text is refused
-- when the program in the pane has not enabled bracketed paste (#{bracket_paste_flag}). Control
-- characters except tab/newline are stripped (no escape sequences reach the pane).
-- vim.g.agent_paste_code = false sends only the "path:lines " reference for selections.
--
-- Codex notes: a paste while codex shows an approval prompt is dropped by codex; long pastes
-- show as a placeholder in its composer and are expanded on submit. WSL2: same as native.
local agent = require("myconfig.agent")

local M = {}

local function warn(msg)
  vim.notify("agent: " .. msg, vim.log.levels.WARN)
end

--- Agents that get pasted text (vim.g.agent_paste_agents, default { "codex" }), as a set.
function M.paste_agents()
  local set = {}
  for _, n in ipairs(vim.g.agent_paste_agents or { "codex" }) do
    set[n] = true
  end
  return set
end

--- "claude" | "paste" | nil (nil: nothing to send to; already notified).
function M.route()
  local forced = vim.g.agent_bridge
  if forced == "claude" or forced == "paste" then
    return forced
  end
  local pane = agent.agent_pane()
  if not pane then
    return "claude"
  end
  local paste = M.paste_agents()
  local kind = agent.agent_kind(pane)
  if kind == "claude" then
    return "claude"
  elseif kind and paste[kind] then
    return "paste"
  end
  local info = agent.pane_info(pane)
  local configured = info and info.configured or ""
  if paste[configured] then
    warn(configured .. " is not running in the agent pane (start it there, then send again)")
    agent.focus_pane(pane)
    return nil
  end
  return "claude"
end

local function run(cmd, stdin)
  local ok, res = pcall(function()
    return vim.system(cmd, { text = true, stdin = stdin }):wait(2000)
  end)
  return ok and res and res.code == 0, (ok and res and res.stderr) or ""
end

--- Paste TEXT into the agent pane (bracketed, no Enter) and focus it. Returns true on success.
function M.paste(text)
  local pane = agent.agent_pane()
  if not pane then
    warn("no agent pane (not in a dev tmux session)")
    return false
  end
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[%z\1-\8\11-\31\127]", "")
  if text == "" then
    return false
  end
  local info = agent.pane_info(pane) or {}
  if text:find("\n", 1, true) and info.bracketed == "0" then
    warn("the agent pane has no bracketed paste; not sending multi-line text")
    return false
  end
  local buf = "nvim-agent-" .. vim.fn.getpid()
  local ok, err = run({ "tmux", "load-buffer", "-b", buf, "-" }, text)
  if ok then
    ok, err = run({ "tmux", "paste-buffer", "-p", "-d", "-b", buf, "-t", pane })
    if not ok then
      run({ "tmux", "delete-buffer", "-b", buf })
    end
  end
  if not ok then
    warn("paste failed: " .. vim.trim(err))
    return false
  end
  agent.focus_pane(pane)
  return true
end

--- ABS relative to the agent's cwd (fallback nvim's cwd); absolute when outside; quoted when it
--- contains whitespace.
function M.relpath(abs, base)
  if not base then
    local info = agent.pane_info()
    base = info and info.cwd ~= "" and info.cwd or vim.fn.getcwd()
  end
  local dir = abs:match("/$") and "/" or ""
  abs = vim.uv.fs_realpath(abs) or vim.fs.normalize(abs)
  base = vim.uv.fs_realpath(base) or base
  local rel = vim.fs.relpath(base, abs)
  local p = rel or abs
  p = p .. ((dir ~= "" and not p:match("/$")) and "/" or "")
  if p:find("%s") then
    p = '"' .. p .. '"'
  end
  return p
end

--- Paste PATHS (absolute) as one space-separated line, with a trailing space for typing on.
function M.send_files(paths)
  if #paths == 0 then
    return false
  end
  local info = agent.pane_info()
  local base = info and info.cwd ~= "" and info.cwd or vim.fn.getcwd()
  local parts = {}
  for _, p in ipairs(paths) do
    parts[#parts + 1] = M.relpath(p, base)
  end
  return M.paste(table.concat(parts, " ") .. " ")
end

--- The visual selection (from an x-mode mapping: still in visual mode). Format: see the header.
function M.send_selection()
  local mode = vim.fn.mode()
  if not (mode == "v" or mode == "V" or mode == "\22") then
    warn("no visual selection")
    return false
  end
  local p1, p2 = vim.fn.getpos("v"), vim.fn.getpos(".")
  local lines = vim.fn.getregion(p1, p2, { type = mode })
  local l1, l2 = math.min(p1[2], p2[2]), math.max(p1[2], p2[2])
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)

  local name = vim.api.nvim_buf_get_name(0)
  local ref = name ~= "" and vim.bo.buftype == "" and M.relpath(name) or "[No Name]"
  ref = ref .. ":" .. l1 .. (l2 ~= l1 and ("-" .. l2) or "")
  if vim.g.agent_paste_code == false and name ~= "" then
    return M.paste(ref .. " ")
  end
  local code = table.concat(lines, "\n")
  -- A fence longer than any backtick run in the code.
  local longest = 0
  for run_ in code:gmatch("`+") do
    longest = math.max(longest, #run_)
  end
  local fence = string.rep("`", math.max(3, longest + 1))
  return M.paste(ref .. "\n" .. fence .. vim.bo.filetype .. "\n" .. code .. "\n" .. fence .. "\n\n")
end

--- The current buffer's file.
function M.send_buffer()
  local name = vim.api.nvim_buf_get_name(0)
  if name == "" or vim.bo.buftype ~= "" then
    warn("current buffer has no file")
    return false
  end
  if vim.bo.modified then
    vim.notify("agent: unsaved changes (the agent reads the file from disk)", vim.log.levels.INFO)
  end
  return M.send_files({ name })
end

--- nvim-tree: marked files/dirs, else the node under the cursor.
function M.send_tree()
  local ok, api = pcall(require, "nvim-tree.api")
  if not ok then
    warn("nvim-tree not available")
    return false
  end
  local nodes = api.marks.list()
  if #nodes == 0 then
    nodes = { api.tree.get_node_under_cursor() }
  end
  local paths = {}
  for _, n in ipairs(nodes) do
    if n and n.absolute_path then
      paths[#paths + 1] = n.absolute_path .. (n.type == "directory" and "/" or "")
    end
  end
  if #paths == 0 then
    warn("no file under the cursor")
    return false
  end
  return M.send_files(paths)
end

return M
